import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';

/// 生成的设备 TLS 材料（EC P-256 自签单证书，无 CA 层——doc/01 §六）。
class DeviceTlsMaterial {
  const DeviceTlsMaterial({
    required this.certificatePem,
    required this.privateKeyPem,
    required this.fingerprintSha256,
  });

  /// PEM 编码证书（自签，subject=issuer）。
  final String certificatePem;

  /// PEM 编码私钥（PKCS#8）。
  final String privateKeyPem;

  /// 证书 DER 的 SHA-256（仅生成时的 PEM 正文哈希；**不是**最终 Device ID）。
  ///
  /// 最终 Device ID 由 [TlsCertificateManager] 按 TLS 握手 `cert.der` 对齐后写入。
  final String fingerprintSha256;
}

/// EC P-256 自签证书生成器（决策 #2：无 CA 层，每设备一张身份证书）。
///
/// 注意：`basic_utils` 生成的证书 DER 在部分平台经 SecurityContext 加载后，
/// 握手呈递字节可能与 PEM 正文解码不完全一致 → 勿直接用 PEM 哈希做钉扎。
class TlsCertificateBuilder {
  static const _validityDays = 3650; // 10 年：设备身份，不轮换

  /// 生成一套全新身份材料（fingerprint 字段为临时 PEM 哈希，启动时会对齐）。
  DeviceTlsMaterial generate({required String deviceLabel}) {
    final keyPair = CryptoUtils.generateEcKeyPair();
    final privateKey = keyPair.privateKey as ECPrivateKey;
    final publicKey = keyPair.publicKey as ECPublicKey;

    final attributes = <String, String>{
      'CN': 'DiuBangWenJian $deviceLabel',
      'O': 'DiuBangWenJian',
    };

    final csrPem = X509Utils.generateEccCsrPem(
      attributes,
      privateKey,
      publicKey,
    );
    final certificatePem = X509Utils.generateSelfSignedCertificate(
      privateKey,
      csrPem,
      _validityDays,
    );

    final der = CryptoUtils.getBytesFromPEMString(certificatePem);
    return DeviceTlsMaterial(
      certificatePem: certificatePem,
      privateKeyPem: CryptoUtils.encodePrivateEcdsaKeyToPkcs8(privateKey),
      fingerprintSha256: sha256.convert(der).toString(),
    );
  }

  /// PEM 正文 Base64 解码后的 SHA-256（诊断/存储完整性用，非钉扎口径）。
  String fingerprintOf(String certificatePem) => sha256
      .convert(CryptoUtils.getBytesFromPEMString(certificatePem))
      .toString();
}
