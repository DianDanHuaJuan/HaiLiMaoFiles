import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../auth/request_signer.dart';
import '../common/app_exception.dart';
import '../common/app_logger.dart';
import '../common/resume_diag_log.dart'; // RESUME-DIAG
import '../identity/peer.dart';
import '../identity/peer_repository.dart';
import '../identity/tls_certificate_builder.dart';
import 'peer_address.dart';

/// 日常受信 API 客户端（doc/02 core/network：peer_api_client）。
///
/// 日常请求（非配对引导）统一走此栈：
/// ① 按指纹查 peers 表 → 取地址 + secret（不在表 = 未配对，直接失败）；
/// ② Bearer shared secret + X-Peer-Fingerprint；
/// ③ TLS 证书固定：badCertificateCallback 验对端证书 DER 指纹 = peer
///    指纹（防 MITM——announce 地址只是线索，证书才是身份）。
///
/// 连接复用：每 peer 一个缓存的 Dio 实例（HttpClient keep-alive）。
/// 本机指纹 [resolveSelfFingerprint] 用时解析，避免启动早期空串被冻死。
class PeerApiClient {
  PeerApiClient({
    required Future<PeerRepository> Function() peerRepository,
    Future<String> Function()? resolveSelfFingerprint,
    String selfFingerprint = '',
    RequestSigner signer = const RequestSigner(),
    Dio? dio,
    Duration connectTimeout = const Duration(seconds: 8),
    Duration receiveTimeout = const Duration(seconds: 12),
  })  : _peerRepository = peerRepository,
        _resolveSelfFingerprint = resolveSelfFingerprint ??
            (() async => selfFingerprint),
        _signer = signer,
        _dio = dio,
        _connectTimeout = connectTimeout,
        _receiveTimeout = receiveTimeout;

  final Future<PeerRepository> Function() _peerRepository;
  final Future<String> Function() _resolveSelfFingerprint;
  final RequestSigner _signer;
  final Dio? _dio;

  final Duration _connectTimeout;
  final Duration _receiveTimeout;

  final Map<String, Dio> _dioByFingerprint = {};

  /// 最近一次成功解析的本机指纹（仅诊断/兼容；发请求请走 [_requireSelfFingerprint]）。
  String get selfFingerprint => _lastSelfFingerprint;
  var _lastSelfFingerprint = '';

  /// 用时取本机指纹；空则再解析一次；仍空则抛错（禁止静默放弃 HTTP）。
  Future<String> _requireSelfFingerprint() async {
    var fp = (await _resolveSelfFingerprint()).trim();
    if (fp.isEmpty || fp == 'unavailable') {
      AppLogger.log(
        'selfFp.empty.retry',
        scope: 'dial',
        details: {'first': fp},
      );
      fp = (await _resolveSelfFingerprint()).trim();
    }
    if (fp.isEmpty || fp == 'unavailable') {
      AppLogger.log('selfFp.empty.giveUp', scope: 'dial');
      throw const AppException(
        code: 'identity_not_ready',
        message: '本机身份未就绪，请稍后重试',
      );
    }
    _lastSelfFingerprint = fp;
    return fp;
  }

  /// GET 受信端点（ping/file_list 等幂等读）。
  Future<PeerApiResponse?> get(
    String fingerprint,
    String path, {
    Map<String, dynamic>? query,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) =>
      _request(
        fingerprint,
        'GET',
        path,
        queryParameters: query,
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
      );

  /// POST 受信端点（阶段 2 互传写操作）。
  Future<PeerApiResponse?> post(
    String fingerprint,
    String path, {
    Object? body,
  }) =>
      _request(fingerprint, 'POST', path, data: body);

  /// PUT 受信端点（NAS 上传等）。
  Future<PeerApiResponse?> put(
    String fingerprint,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) =>
      _request(fingerprint, 'PUT', path, data: body, queryParameters: query);

  /// PUT 原始字节（文件上传）。
  Future<PeerApiResponse?> putBytes(
    String fingerprint,
    String path, {
    required List<int> bytes,
    Map<String, dynamic>? query,
    String contentType = 'application/octet-stream',
  }) =>
      putStream(
        fingerprint,
        path,
        stream: Stream<List<int>>.value(bytes),
        contentLength: bytes.length,
        query: query,
        contentType: contentType,
      );

  /// PUT 流式上传（大文件备份）。
  Future<PeerApiResponse?> putStream(
    String fingerprint,
    String path, {
    required Stream<List<int>> stream,
    int? contentLength,
    Map<String, dynamic>? query,
    String contentType = 'application/octet-stream',
  }) async {
    final selfFp = await _requireSelfFingerprint();
    final repository = await _peerRepository();
    final peer = await repository.findByFingerprint(fingerprint);
    if (peer == null) return null;
    final parsed = PeerAddress.tryParse(peer.lastSeenAddress);
    if (parsed == null) return null;
    final dio = _dioFor(peer);
    dio.options.receiveTimeout = const Duration(minutes: 30);
    dio.options.sendTimeout = const Duration(minutes: 30);
    final headers = _signer
        .sign(fingerprint: selfFp, secret: peer.secret)
        .toMap();
    headers['content-type'] = contentType;
    if (contentLength != null) {
      headers['content-length'] = '$contentLength';
    }
    final uri = parsed.toHttpsUri(path);
    try {
      final response = await dio.put<dynamic>(
        uri.toString(),
        data: stream,
        queryParameters: query,
        options: Options(
          headers: headers,
          contentType: contentType,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 300,
        ),
      );
      return PeerApiResponse(
        statusCode: response.statusCode ?? 200,
        data: response.data,
      );
    } on DioException catch (error) {
      AppLogger.log(
        'putStream failed: ${_classifyDialFailure(error)}',
        scope: 'dial',
        details: {'status': error.response?.statusCode},
      );
      return null;
    }
  }

  /// 解析受信 GET 的绝对 URL + 鉴权头（供 media_kit 在线流式播放）。
  ///
  /// 注意：media_kit/mpv 不走 Dio 证书钉扎；调用方需自行配置 TLS
  ///（局域网可 `tls-verify=no`，鉴权仍靠 Bearer）。
  Future<({String url, Map<String, String> headers})?> authenticatedGetTarget(
    String fingerprint,
    String path, {
    Map<String, dynamic>? query,
  }) async {
    final selfFp = await _requireSelfFingerprint();
    final repository = await _peerRepository();
    final peer = await repository.findByFingerprint(fingerprint);
    if (peer == null) return null;
    final parsed = PeerAddress.tryParse(peer.lastSeenAddress);
    if (parsed == null) return null;
    final headers = _signer
        .sign(fingerprint: selfFp, secret: peer.secret)
        .toMap();
    var uri = parsed.toHttpsUri(path);
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(
        queryParameters: {
          for (final e in query.entries)
            if (e.value != null) e.key: '${e.value}',
        },
      );
    }
    return (url: uri.toString(), headers: headers);
  }

  /// 下载整文件（报价原件）；失败返回 null。
  ///
  /// 小文件/测试仍可用；大文件请用 [downloadToFile]。
  Future<List<int>?> downloadBytes(
    String fingerprint,
    String path, {
    Map<String, dynamic>? query,
  }) async {
    final selfFp = await _requireSelfFingerprint();
    final repository = await _peerRepository();
    final peer = await repository.findByFingerprint(fingerprint);
    if (peer == null) return null;
    final parsed = PeerAddress.tryParse(peer.lastSeenAddress);
    if (parsed == null) return null;

    final dio = _dioFor(peer);
    dio.options.receiveTimeout = const Duration(minutes: 30);
    final headers = _signer
        .sign(fingerprint: selfFp, secret: peer.secret)
        .toMap();
    final uri = parsed.toHttpsUri(path);
    try {
      final response = await dio.get<List<int>>(
        uri.toString(),
        queryParameters: query,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          validateStatus: (status) => status == 200,
        ),
      );
      return response.data;
    } on DioException catch (error) {
      AppLogger.log(
        'download failed: ${_classifyDialFailure(error)}',
        scope: 'dial',
        details: {
          'fp': fingerprint.substring(0, 8),
          'uri': uri.toString(),
        },
      );
      return null;
    }
  }

  /// 流式下载到本地文件；支持 [rangeStart] Range 续传。
  ///
  /// 成功返回写入总字节（含已续传部分起点之后的新字节 + rangeStart）。
  /// [onBytes] 每块回调累计已写字节（含 rangeStart 偏移）。
  Future<int?> downloadToFile(
    String fingerprint,
    String path, {
    required File destFile,
    Map<String, dynamic>? query,
    int rangeStart = 0,
    void Function(int cumulativeBytes)? onBytes,
    void Function(List<int> chunk)? onChunk,
  }) async {
    final selfFp = await _requireSelfFingerprint();
    final repository = await _peerRepository();
    final peer = await repository.findByFingerprint(fingerprint);
    if (peer == null) {
      AppLogger.log(
        'downloadToFile.null',
        scope: 'multidl',
        details: {
          'why': 'peer_not_in_table',
          'fp': fingerprint.length >= 8 ? fingerprint.substring(0, 8) : fingerprint,
          'path': path,
          'query': '$query',
        },
      );
      return null;
    }
    final parsed = PeerAddress.tryParse(peer.lastSeenAddress);
    if (parsed == null) {
      AppLogger.log(
        'downloadToFile.null',
        scope: 'multidl',
        details: {
          'why': 'bad_lastSeenAddress',
          'fp': fingerprint.substring(0, 8),
          'lastSeen': peer.lastSeenAddress,
          'path': path,
        },
      );
      return null;
    }

    final dio = _dioFor(peer);
    dio.options.receiveTimeout = const Duration(minutes: 30);
    final headers = _signer
        .sign(fingerprint: selfFp, secret: peer.secret)
        .toMap();
    if (rangeStart > 0) {
      headers['range'] = 'bytes=$rangeStart-';
    }
    final uri = parsed.toHttpsUri(path);
    AppLogger.log(
      'downloadToFile.begin',
      scope: 'multidl',
      details: {
        'fp': fingerprint.substring(0, 8),
        'selfFp': selfFp.substring(0, 8),
        'uri': uri.toString(),
        'query': '$query',
        'rangeStart': rangeStart,
        'dest': destFile.path,
      },
    );
    try {
      final response = await dio.get<ResponseBody>(
        uri.toString(),
        queryParameters: query,
        options: Options(
          headers: headers,
          responseType: ResponseType.stream,
          validateStatus: (status) =>
              status == 200 || status == 206,
        ),
      );
      final body = response.data;
      if (body == null) {
        AppLogger.log(
          'downloadToFile.null',
          scope: 'multidl',
          details: {
            'why': 'response_body_null',
            'status': response.statusCode,
            'uri': uri.toString(),
            'query': '$query',
          },
        );
        return null;
      }

      final sink = destFile.openWrite(
        mode: rangeStart > 0 ? FileMode.append : FileMode.write,
      );
      var written = rangeStart;
      try {
        await for (final chunk in body.stream) {
          sink.add(chunk);
          onChunk?.call(chunk);
          written += chunk.length;
          onBytes?.call(written);
        }
        await sink.flush();
        await sink.close();
        AppLogger.log(
          'downloadToFile.ok',
          scope: 'multidl',
          details: {
            'status': response.statusCode,
            'written': written,
            'uri': uri.toString(),
            'dest': destFile.path,
          },
        );
        return written;
      } catch (e) {
        await sink.close();
        AppLogger.log(
          'downloadToFile.streamError',
          scope: 'multidl',
          error: e,
          details: {
            'writtenSoFar': written,
            'uri': uri.toString(),
            'dest': destFile.path,
          },
        );
        rethrow;
      }
    } on AppException {
      rethrow;
    } on DioException catch (error) {
      AppLogger.log(
        'downloadToFile failed: ${_classifyDialFailure(error)}',
        scope: 'dial',
        details: {
          'fp': fingerprint.substring(0, 8),
          'uri': uri.toString(),
          'rangeStart': rangeStart,
        },
      );
      AppLogger.log(
        'downloadToFile.null',
        scope: 'multidl',
        details: {
          'why': 'dio_exception',
          'classify': _classifyDialFailure(error),
          'dioType': error.type.name,
          'status': error.response?.statusCode,
          'statusMessage': error.response?.statusMessage,
          'message': error.message,
          'error': '${error.error}',
          'uri': uri.toString(),
          'query': '$query',
          'rangeStart': rangeStart,
        },
      );
      return null;
    } catch (e) {
      AppLogger.log(
        'downloadToFile.null',
        scope: 'multidl',
        error: e,
        details: {
          'why': 'other_exception',
          'uri': uri.toString(),
          'query': '$query',
        },
      );
      return null;
    }
  }

  Future<PeerApiResponse?> _request(
    String fingerprint,
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) async {
    late final String selfFp;
    try {
      selfFp = await _requireSelfFingerprint();
    } on AppException catch (e) {
      AppLogger.log(
        'dial skip: identity_not_ready',
        scope: 'dial',
        details: {'message': e.message},
      );
      return null;
    }
    final repository = await _peerRepository();
    final peer = await repository.findByFingerprint(fingerprint);
    if (peer == null) {
      AppLogger.log(
        'dial skip: peer not in table',
        scope: 'dial',
        details: {'fp': fingerprint.substring(0, 8)},
      );
      return null;
    }
    final parsed = PeerAddress.tryParse(peer.lastSeenAddress);
    if (parsed == null) {
      AppLogger.log(
        'dial skip: bad/missing address',
        scope: 'dial',
        details: {
          'fp': fingerprint.substring(0, 8),
          'address': peer.lastSeenAddress,
        },
      );
      return null;
    }

    final uri = parsed.toHttpsUri(path);
    final isPing = path.contains('ping');
    final cachedDio =
        _dio != null || _dioByFingerprint.containsKey(peer.fingerprint);
    if (isPing) {
      ResumeDiag.log('peer.dio.ping.begin', {
        'fp': ResumeDiag.shortFp(fingerprint),
        'uri': uri.toString(),
        'cachedDio': cachedDio,
        'connectMs': (connectTimeout ?? _connectTimeout).inMilliseconds,
        'recvMs': (receiveTimeout ?? _receiveTimeout).inMilliseconds,
      });
    }
    final dioSw = Stopwatch()..start();
    final dio = _dioFor(peer);
    final savedReceive = dio.options.receiveTimeout;
    if (receiveTimeout != null) {
      dio.options.receiveTimeout = receiveTimeout;
    }
    final headers = _signer
        .sign(
          fingerprint: selfFp,
          secret: peer.secret,
        )
        .toMap();
    if (data != null) {
      headers['content-type'] = 'application/json';
    }
    try {
      final response = await dio.request<dynamic>(
        uri.toString(),
        data: data is Map || data is List ? jsonEncode(data) : data,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          headers: headers,
          connectTimeout: connectTimeout,
          receiveTimeout: receiveTimeout,
          // 放行业务层常见状态，由调用方区分 503/401，避免一律当成「不可达」。
          validateStatus: (status) =>
              status != null && status >= 200 && status < 600,
        ),
      );
      if (isPing) {
        ResumeDiag.log('peer.dio.ping.end', {
          'fp': ResumeDiag.shortFp(fingerprint),
          'status': response.statusCode,
          'ms': dioSw.elapsedMilliseconds,
        });
      }
      return PeerApiResponse(
        statusCode: response.statusCode ?? 0,
        data: response.data,
      );
    } on DioException catch (error) {
      final reason = _classifyDialFailure(error);
      if (isPing) {
        ResumeDiag.log('peer.dio.ping.fail', {
          'fp': ResumeDiag.shortFp(fingerprint),
          'reason': reason,
          'type': error.type.name,
          'ms': dioSw.elapsedMilliseconds,
        });
      }
      AppLogger.log(
        'dial failed: $reason',
        scope: 'dial',
        details: {
          'fp': fingerprint.substring(0, 8),
          'uri': uri.toString(),
          'type': error.type.name,
          'status': error.response?.statusCode,
        },
      );
      return null;
    } finally {
      if (receiveTimeout != null) {
        dio.options.receiveTimeout = savedReceive;
      }
    }
  }

  String _classifyDialFailure(DioException error) {
    final status = error.response?.statusCode;
    if (status == 401) return 'unauthorized';
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return 'timeout';
    }
    if (error.type == DioExceptionType.badCertificate) {
      return 'tls_pin_mismatch';
    }
    if (error.type == DioExceptionType.connectionError) {
      return 'unreachable';
    }
    if (status != null) return 'http_$status';
    return 'unknown';
  }

  /// 每 peer 专属 Dio（证书固定绑定指纹；HttpClient 内部连接池复用）。
  Dio _dioFor(Peer peer) {
    final injected = _dio;
    if (injected != null) return injected; // 测试注入单例
    final cached = _dioByFingerprint[peer.fingerprint];
    if (cached != null) return cached;

    final dio = Dio();
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        ResumeDiag.log('peer.dio.newHttpClient', {
          'fp': ResumeDiag.shortFp(peer.fingerprint),
        });
        return HttpClient()
          ..badCertificateCallback = (cert, _, _) {
            return CertificateFingerprint.fromDer(cert.der) == peer.fingerprint;
          };
      },
    );
    dio.options
      ..connectTimeout = _connectTimeout
      ..receiveTimeout = _receiveTimeout;
    _dioByFingerprint[peer.fingerprint] = dio;
    return dio;
  }

  /// 对端吊销/地址变更后清缓存。
  void invalidate(String fingerprint) => _dioByFingerprint.remove(fingerprint);
}

/// 受信应答（200 才非 null）。
class PeerApiResponse {
  const PeerApiResponse({required this.statusCode, required this.data});

  final int statusCode;
  final dynamic data;
}
