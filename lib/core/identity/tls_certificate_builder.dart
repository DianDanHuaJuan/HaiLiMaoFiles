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

  /// 证书 DER 的 SHA-256 十六进制指纹 = Device ID（Syncthing 式）。
  final String fingerprintSha256;
}

/// EC P-256 自签证书生成器（决策 #2：无 CA 层，每设备一张身份证书）。
///
/// 数据流参考旧服务端 ServerTlsCertificateBuilder 的 EC 密钥生成与
/// ASN.1 组装路径；本项目去 CA 层：CSR → 自签证书一步完成。
class TlsCertificateBuilder {
  static const _validityDays = 3650; // 10 年：设备身份，不轮换

  /// 生成一套全新身份材料。
  DeviceTlsMaterial generate({required String deviceLabel}) {
    final keyPair = CryptoUtils.generateEcKeyPair();
    final privateKey = keyPair.privateKey as ECPrivateKey;
    final publicKey = keyPair.publicKey as ECPublicKey;

    final attributes = <String, String>{
      'CN': 'DiuBangWenJian $deviceLabel',
      'O': 'DiuBangWenJian',
    };

    // CSR → 自签证书（issuer=subject=CN）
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

  /// 从 PEM 证书计算 SHA-256 指纹（加载已有证书时复核身份用）。
  String fingerprintOf(String certificatePem) => sha256
      .convert(CryptoUtils.getBytesFromPEMString(certificatePem))
      .toString();
}
