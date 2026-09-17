import 'dart:io';

import 'identity_key_store.dart';
import 'tls_certificate_builder.dart';

/// 证书加载/缓存/失效重建（doc/02 core/identity）。
///
/// 首次启动生成身份材料 → 存 [IdentityKeyStore]；后续启动加载并复核指纹。
/// 对外只暴露：[certificatePem]、[privateKeyPem]、[fingerprintSha256]。
class TlsCertificateManager {
  TlsCertificateManager({required this.keyStore})
      : _builder = TlsCertificateBuilder();

  final IdentityKeyStore keyStore;
  final TlsCertificateBuilder _builder;

  DeviceTlsMaterial? _material;

  /// 当前身份材料（未加载则触发加载/生成）。
  Future<DeviceTlsMaterial> get material async {
    _material ??= await _loadOrGenerate();
    return _material!;
  }

  /// 当前证书指纹（Device ID）。
  Future<String> get fingerprint async => (await material).fingerprintSha256;

  /// 客户端 SecurityContext（含本机证书私钥；预留，日常拨号用证书固定即可）。
  Future<SecurityContext> clientSecurityContext() async {
    final m = await material;
    final context = SecurityContext(withTrustedRoots: false);
    context.useCertificateChainBytes(m.certificatePem.codeUnits);
    context.usePrivateKeyBytes(m.privateKeyPem.codeUnits);
    return context;
  }

  /// 服务端 SecurityContext（bindSecure 用）。
  Future<SecurityContext> serverSecurityContext() async {
    final m = await material;
    final context = SecurityContext(withTrustedRoots: false);
    context.useCertificateChainBytes(m.certificatePem.codeUnits);
    context.usePrivateKeyBytes(m.privateKeyPem.codeUnits);
    return context;
  }

  Future<DeviceTlsMaterial> _loadOrGenerate() async {
    final stored = await keyStore.load();
    if (stored != null) {
      // 复核：PEM 完整性 → 指纹重算一致即信任缓存
      final recomputed = _builder.fingerprintOf(stored.certificatePem);
      if (recomputed == stored.fingerprintSha256) {
        return stored;
      }
      // 指纹不一致（存储损坏）→ 重建身份
    }
    final generated = _builder.generate(deviceLabel: _randomLabel());
    await keyStore.save(generated);
    return generated;
  }

  String _randomLabel() {
    final r = DateTime.now().microsecondsSinceEpoch % 1000000;
    return 'D$r';
  }
}
