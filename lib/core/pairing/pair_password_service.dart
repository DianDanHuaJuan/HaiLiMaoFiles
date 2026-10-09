import 'dart:async';

import '../common/key_value_store.dart';
import 'qr_crypto.dart';

/// 密码配对服务（决策 #15：与扫码引导等效的对等信任）。
///
/// 服务侧：密码生成/存储/校验 + 失败限速（连错 5 次锁 60s）。
/// 客户侧：密码派生密钥（供 enroll 载荷加密，走 [PairingCrypto.deriveKeyFromPassword]）。
class PairPasswordService {
  static const _kPassword = 'pairing.password';

  /// 限速：连续失败 [maxFailures] 次锁定 [lockout]。
  static const maxFailures = 5;
  static const lockout = Duration(seconds: 60);

  PairPasswordService({required this.keyValueStore})
      : _crypto = PairingCrypto();

  final KeyValueStore keyValueStore;
  final PairingCrypto _crypto;

  int _failures = 0;
  DateTime? _lockedUntil;

  /// 当前配对密码（未设置则生成并持久化 8 位数字密码）。
  Future<String> password() async {
    final stored = keyValueStore.getString(_kPassword);
    if (stored != null) return stored;
    final generated = _crypto.generatePassword();
    await keyValueStore.setString(_kPassword, generated);
    return generated;
  }

  /// 重新生成密码（概览「重新生成」按钮）。已锁定的失败计数同步清零。
  Future<String> regenerate() async {
    final generated = _crypto.generatePassword();
    await keyValueStore.setString(_kPassword, generated);
    _resetFailures();
    _clearKeyCache();
    return generated;
  }

  /// 服务侧校验：限速窗口内直接拒绝；命中清零计数，未命中累加并可能上锁。
  /// 返回 true=密码正确。
  Future<bool> verify(String candidate) async {
    if (isLocked) return false;

    final expected = await password();
    if (candidate == expected) {
      _resetFailures();
      return true;
    }

    _failures++;
    if (_failures >= maxFailures) {
      _lockedUntil = DateTime.now().add(lockout);
    }
    return false;
  }

  /// 当前是否处于锁定窗口。
  bool get isLocked {
    final until = _lockedUntil;
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _lockedUntil = null; // 窗口已过，解除
      return false;
    }
    return true;
  }

  /// 剩余锁定秒数（UI 提示用；未锁定返回 0）。
  int get remainingLockSeconds {
    final until = _lockedUntil;
    if (until == null || !isLocked) return 0;
    return until.difference(DateTime.now()).inSeconds;
  }

  /// 客户侧 / 宿主侧：密码派生密钥（PBKDF2 较慢，按密码缓存）。
  Future<List<int>> deriveKey(String password) async {
    if (_cachedPassword == password && _cachedKey != null) {
      return _cachedKey!;
    }
    final key = await _crypto.deriveKeyFromPassword(password);
    _cachedPassword = password;
    _cachedKey = key;
    return key;
  }

  void _resetFailures() {
    _failures = 0;
    _lockedUntil = null;
  }

  void _clearKeyCache() {
    _cachedPassword = null;
    _cachedKey = null;
  }

  String? _cachedPassword;
  List<int>? _cachedKey;
}

/// 一次性票据 + X25519 会话私钥（配对会话防重放）。
class PairingTicketRegistry {
  /// 票据有效期（签发后未使用即作废）。
  static const validity = Duration(minutes: 10);

  final PairingCrypto _crypto;
  final Map<String, _TicketSession> _issued = {};

  PairingTicketRegistry({PairingCrypto? crypto})
      : _crypto = crypto ?? PairingCrypto();

  /// 签发新票据并绑定宿主临时私钥（生成二维码时）。
  String issue({required List<int> privateKeyBytes}) {
    final ticket = _crypto.generateTicket();
    _issued[ticket] = _TicketSession(
      issuedAt: DateTime.now(),
      privateKeyBytes: List<int>.from(privateKeyBytes),
    );
    _sweepExpired();
    return ticket;
  }

  /// 读取会话私钥（不消费；解密前用）。
  List<int>? peekPrivateKey(String ticket) {
    _sweepExpired();
    return _issued[ticket]?.privateKeyBytes;
  }

  /// 消费票据（enroll 校验时）：有效且未用 → 消费成功并移除。
  bool consume(String ticket) {
    _sweepExpired();
    final session = _issued.remove(ticket);
    return session != null;
  }

  void _sweepExpired() {
    final now = DateTime.now();
    _issued.removeWhere((_, s) => now.difference(s.issuedAt) > validity);
  }
}

class _TicketSession {
  const _TicketSession({
    required this.issuedAt,
    required this.privateKeyBytes,
  });

  final DateTime issuedAt;
  final List<int> privateKeyBytes;
}
