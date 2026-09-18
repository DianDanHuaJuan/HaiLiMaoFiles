import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';

import '../common/app_logger.dart';
import 'identity_key_store.dart';
import 'tls_certificate_builder.dart';

/// 证书加载/缓存；Device ID **只认** TLS 握手呈递的 `cert.der` SHA-256。
///
/// ## 为何 QR 指纹曾与钉扎不一致
///
/// 旧口径：`SHA256(CryptoUtils.getBytesFromPEMString(pem))`（PEM 正文 Base64 解码）。
/// 钉扎口径：`SHA256(X509Certificate.der)`（对端握手实际字节）。
///
/// 理论上 PEM 正文 == DER；但若生成器写出**非严格 DER**（长度字段非最短编码等），
/// Android/BoringSSL 加载后再呈递时可能给出**规范化后的 DER**，字节不同 → 哈希不同。
/// （同类问题见 keytool vs openssl 指纹不一致：编码差异而非两张证。）
///
/// 统一方法：启动时本机 HTTPS 自连，以握手 `cert.der` 哈希为唯一 Device ID
/// （与 `badCertificateCallback` 完全同一套字节）。
class TlsCertificateManager {
  TlsCertificateManager({required this.keyStore})
      : _builder = TlsCertificateBuilder();

  final IdentityKeyStore keyStore;
  final TlsCertificateBuilder _builder;

  Future<DeviceTlsMaterial>? _materialFuture;

  Future<DeviceTlsMaterial> get material =>
      _materialFuture ??= _loadOrGenerate();

  Future<String> get fingerprint async => (await material).fingerprintSha256;

  Future<SecurityContext> clientSecurityContext() async =>
      _securityContext(await material);

  Future<SecurityContext> serverSecurityContext() async =>
      _securityContext(await material);

  SecurityContext _securityContext(DeviceTlsMaterial m) {
    final context = SecurityContext(withTrustedRoots: false);
    context.useCertificateChainBytes(utf8.encode(m.certificatePem));
    context.usePrivateKeyBytes(utf8.encode(m.privateKeyPem));
    return context;
  }

  Future<DeviceTlsMaterial> _loadOrGenerate() async {
    DeviceTlsMaterial base;
    final stored = await keyStore.load();
    if (stored != null) {
      try {
        _builder.fingerprintOf(stored.certificatePem);
        base = stored;
      } catch (_) {
        base = _builder.generate(deviceLabel: _randomLabel());
        await keyStore.save(base);
      }
    } else {
      base = _builder.generate(deviceLabel: _randomLabel());
      await keyStore.save(base);
    }
    return _reconcilePresentedFingerprint(base);
  }

  Future<DeviceTlsMaterial> _reconcilePresentedFingerprint(
    DeviceTlsMaterial material,
  ) async {
    final diag = await _probeFingerprintDiagnostics(material);
    if (diag == null) {
      AppLogger.log(
        'fingerprint probe failed; keeping stored value',
        scope: 'identity',
        details: {'storedFp': _fp8(material.fingerprintSha256)},
      );
      return material;
    }

    // 详细对比：便于实测确认根因（PEM 解码 DER vs 握手 DER）
    AppLogger.log(
      'fingerprint diagnostics',
      scope: 'identity',
      details: {
        'pemBodyLen': diag.pemBodyDer.length,
        'handshakeDerLen': diag.handshakeDer.length,
        'pemBodyEqualsHandshakeDer': diag.pemBodyEqualsHandshake,
        'pemBodyHash': diag.pemBodyHash,
        'handshakeDerHash': diag.handshakeDerHash,
        'handshakePemReparsedHash': diag.handshakePemReparsedHash,
        'storedFp': material.fingerprintSha256,
        'pemBodyHead': _hexHead(diag.pemBodyDer),
        'pemBodyTail': _hexTail(diag.pemBodyDer),
        'handshakeHead': _hexHead(diag.handshakeDer),
        'handshakeTail': _hexTail(diag.handshakeDer),
        'loadApi': 'utf8.encode(pem)',
      },
    );

    if (diag.handshakeDerHash == material.fingerprintSha256) {
      AppLogger.log(
        'fingerprint OK (Device ID == handshake cert.der)',
        scope: 'identity',
        details: {'fp': _fp8(diag.handshakeDerHash)},
      );
      return material;
    }

    AppLogger.log(
      'fingerprint ROOT CAUSE: Device ID must follow handshake DER; '
      'PEM-body hash differs (non-canonical encoding or old stored fp)',
      scope: 'identity',
      details: {
        'was': material.fingerprintSha256,
        'pemBodyHash': diag.pemBodyHash,
        'nowHandshakeDer': diag.handshakeDerHash,
        'bytesEqual': diag.pemBodyEqualsHandshake,
      },
    );

    final updated = DeviceTlsMaterial(
      certificatePem: material.certificatePem,
      privateKeyPem: material.privateKeyPem,
      fingerprintSha256: diag.handshakeDerHash,
    );
    await keyStore.save(updated);
    return updated;
  }

  Future<_FpDiag?> _probeFingerprintDiagnostics(
    DeviceTlsMaterial material,
  ) async {
    HttpServer? server;
    HttpClient? client;
    try {
      final pemBodyDer = CryptoUtils.getBytesFromPEMString(
        material.certificatePem,
      );
      final context = _securityContext(material);
      server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      server.listen((req) async {
        req.response.statusCode = 200;
        req.response.write('ok');
        await req.response.close();
      });

      Uint8List? handshakeDer;
      String? handshakePem;
      client = HttpClient()
        ..badCertificateCallback = (cert, host, port) {
          handshakeDer = Uint8List.fromList(cert.der);
          handshakePem = cert.pem;
          return true;
        };
      final response = await client
          .getUrl(Uri.parse('https://127.0.0.1:${server.port}/'))
          .timeout(const Duration(seconds: 5))
          .then((r) => r.close().timeout(const Duration(seconds: 5)));
      await response.drain<void>();

      final der = handshakeDer;
      if (der == null) return null;

      String? reparsedHash;
      try {
        if (handshakePem != null && handshakePem!.isNotEmpty) {
          reparsedHash = sha256
              .convert(CryptoUtils.getBytesFromPEMString(handshakePem!))
              .toString();
        }
      } catch (_) {}

      return _FpDiag(
        pemBodyDer: pemBodyDer,
        handshakeDer: der,
        pemBodyHash: sha256.convert(pemBodyDer).toString(),
        handshakeDerHash: sha256.convert(der).toString(),
        handshakePemReparsedHash: reparsedHash,
      );
    } catch (error, st) {
      AppLogger.log(
        'fingerprint probe error',
        scope: 'identity',
        error: error,
        stackTrace: st,
      );
      return null;
    } finally {
      client?.close(force: true);
      await server?.close(force: true);
    }
  }

  static String _fp8(String fp) =>
      fp.length <= 8 ? fp : '${fp.substring(0, 8)}…';

  static String _hexHead(List<int> bytes) {
    final n = bytes.length < 16 ? bytes.length : 16;
    return bytes
        .sublist(0, n)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static String _hexTail(List<int> bytes) {
    if (bytes.isEmpty) return '';
    final start = bytes.length > 16 ? bytes.length - 16 : 0;
    return bytes
        .sublist(start)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  String _randomLabel() {
    final r = DateTime.now().microsecondsSinceEpoch % 1000000;
    return 'D$r';
  }
}

class _FpDiag {
  _FpDiag({
    required this.pemBodyDer,
    required this.handshakeDer,
    required this.pemBodyHash,
    required this.handshakeDerHash,
    required this.handshakePemReparsedHash,
  });

  final Uint8List pemBodyDer;
  final Uint8List handshakeDer;
  final String pemBodyHash;
  final String handshakeDerHash;
  final String? handshakePemReparsedHash;

  bool get pemBodyEqualsHandshake {
    if (pemBodyDer.length != handshakeDer.length) return false;
    for (var i = 0; i < pemBodyDer.length; i++) {
      if (pemBodyDer[i] != handshakeDer[i]) return false;
    }
    return true;
  }
}
