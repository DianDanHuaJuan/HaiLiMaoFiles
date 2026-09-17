import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// 配对 enroll 上报通道抽象（cubit 依赖此接口；测试注入假实现）。
abstract class PairingEnrollTransport {
  /// POST 加密 enroll 到对端配对端点。
  ///
  /// 返回应答 sealed 字符串；网络不可达/被拒绝（403）/载荷异常返回 null。
  /// [expectedFingerprint] 非空时校验服务端证书指纹一致（扫码路径）；
  /// null 则信任任意自签证书（密码路径 TOFU）。
  /// [extraBody]：扫码路径附带 client_pub / ticket。
  Future<String?> postEnroll({
    required String host,
    required int port,
    required String path,
    required String sealed,
    String? expectedFingerprint,
    Map<String, dynamic>? extraBody,
  });
}

/// dio 实现：自签证书指纹校验（无 CA 层，Syncthing 式证书固定）。
class PairingRemoteDataSource implements PairingEnrollTransport {
  const PairingRemoteDataSource();

  @override
  Future<String?> postEnroll({
    required String host,
    required int port,
    required String path,
    required String sealed,
    String? expectedFingerprint,
    Map<String, dynamic>? extraBody,
  }) async {
    final dio = Dio();
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => HttpClient()
        ..badCertificateCallback = (cert, _, _) {
          if (expectedFingerprint == null) return true;
          final der = sha256.convert(cert.der).toString();
          return der == expectedFingerprint;
        },
    );
    dio.options
      ..connectTimeout = const Duration(seconds: 10)
      ..receiveTimeout = const Duration(seconds: 15);

    try {
      final response = await dio.post<Map<String, dynamic>>(
        'https://$host:$port$path',
        data: <String, dynamic>{
          'sealed': sealed,
          ...?extraBody,
        },
        options: Options(
          contentType: 'application/json',
          validateStatus: (status) => status == 200,
        ),
      );
      return response.data?['sealed'] as String?;
    } catch (_) {
      return null;
    }
  }
}
