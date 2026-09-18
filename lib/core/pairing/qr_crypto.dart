import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// 配对 enroll 载荷加密（doc/02 core/pairing：qr_crypto）。
///
/// 扫码：X25519 临时密钥协商 → HKDF-SHA256 派生 AES-256-GCM 会话密钥。
/// 密码：PBKDF2-SHA256 派生同一长度密钥，复用 seal/open。
class PairingCrypto {
  static const _pairingInfo = 'diubangwenjian/pairing/v1';

  /// X25519 密钥对（临时，仅配对会话期间存活）。
  Future<SimpleKeyPair> generateEphemeralKeyPair() => X25519().newKeyPair();

  /// 提取公钥字节（二维码 / enroll 请求携带）。
  Future<List<int>> publicKeyBytes(SimpleKeyPair keyPair) async {
    final publicKey = await keyPair.extractPublicKey();
    return publicKey.bytes;
  }

  /// 从原始私钥字节重建密钥对（宿主侧按 ticket 取回会话私钥）。
  Future<SimpleKeyPair> keyPairFromPrivateBytes(List<int> privateKeyBytes) =>
      X25519().newKeyPairFromSeed(privateKeyBytes);

  /// 生成 8 位配对密码（概览展示，决策 #15）：去易混淆字符。
  String generatePassword() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
    final random = Random.secure();
    return List.generate(
      8,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
  }

  /// X25519 协商 + HKDF 派生共享密钥。
  Future<List<int>> deriveSharedKey({
    required SimpleKeyPair ephemeralPrivate,
    required List<int> peerPublicKeyBytes,
  }) async {
    final sharedSecret = await X25519().sharedSecretKey(
      keyPair: ephemeralPrivate,
      remotePublicKey: SimplePublicKey(
        peerPublicKeyBytes,
        type: KeyPairType.x25519,
      ),
    );
    final secretBytes = await sharedSecret.extractBytes();
    final derived = await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(
      secretKey: SecretKey(secretBytes),
      info: utf8.encode(_pairingInfo),
      nonce: const <int>[],
    );
    return derived.extractBytes();
  }

  /// 密码派生密钥（密码配对路径，PBKDF2-SHA256，100k 轮）。
  /// 同实例对同一密码缓存，避免 build+consume / 宿主重复派生超时。
  Future<List<int>> deriveKeyFromPassword(String password) async {
    if (_cachedPassword == password && _cachedPasswordKey != null) {
      return _cachedPasswordKey!;
    }
    final salt = utf8.encode('diubangwenjian/pair-password');
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 100000,
      bits: 256,
    );
    final key = await kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final bytes = await key.extractBytes();
    _cachedPassword = password;
    _cachedPasswordKey = bytes;
    return bytes;
  }

  String? _cachedPassword;
  List<int>? _cachedPasswordKey;

  /// AES-256-GCM 加密（enroll 载荷）。
  Future<String> seal({
    required List<int> key,
    required Map<String, Object?> plaintext,
  }) async {
    final nonce = Uint8List.fromList(
      List.generate(12, (_) => Random.secure().nextInt(256)),
    );
    final secretBox = await AesGcm.with256bits().encrypt(
      utf8.encode(jsonEncode(plaintext)),
      secretKey: SecretKey(key),
      nonce: nonce,
    );
    final combined = [...nonce, ...secretBox.cipherText, ...secretBox.mac.bytes];
    return base64Url.encode(combined);
  }

  /// AES-256-GCM 解密（配对端点收到 enroll 时）。
  Future<Map<String, dynamic>?> open({
    required List<int> key,
    required String sealed,
  }) async {
    try {
      final combined = base64Url.decode(sealed);
      final nonce = combined.sublist(0, 12);
      final mac = combined.sublist(combined.length - 16);
      final cipherText = combined.sublist(12, combined.length - 16);
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: SecretKey(key),
      );
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// 一次性票据：随机 16 字节 hex。
  String generateTicket() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
