import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 物理设备稳定线索（重装后用于配对合并，不参与授权）。
///
/// - Android：`ANDROID_ID`（同签名卸载重装通常不变）
/// - iOS：`identifierForVendor`
/// - 其它/失败：Secure Storage 内持久 UUID 兜底（重装会丢，合并不了）
class StableDeviceIdService {
  StableDeviceIdService({
    DeviceInfoPlugin? deviceInfo,
    FlutterSecureStorage? secureStorage,
    Future<String?> Function()? androidIdResolver,
    Future<String?> Function()? idfvResolver,
  })  : _deviceInfo = deviceInfo ?? DeviceInfoPlugin(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _androidIdResolver = androidIdResolver,
        _idfvResolver = idfvResolver;

  static const _fallbackKey = 'identity.stable_device_id.fallback';
  static const _hashSalt = 'diubangwenjian.stable.v1';

  final DeviceInfoPlugin _deviceInfo;
  final FlutterSecureStorage _secureStorage;
  final Future<String?> Function()? _androidIdResolver;
  final Future<String?> Function()? _idfvResolver;

  String? _cachedHash;

  /// 对外交换用的稳定 ID 哈希（hex SHA-256），永不回传明文物理 ID。
  Future<String> stableIdHash() async {
    if (_cachedHash != null) return _cachedHash!;
    final raw = await _resolveRawId();
    final hash = hashStableId(raw);
    _cachedHash = hash;
    return hash;
  }

  /// 纯函数：明文 → 哈希（单测 / 对端比对用同一算法）。
  static String hashStableId(String rawId) {
    final bytes = utf8.encode('$_hashSalt|$rawId');
    return sha256.convert(bytes).toString();
  }

  Future<String> _resolveRawId() async {
    if (!kIsWeb && Platform.isAndroid) {
      final id = await _resolveAndroidId();
      if (id != null && id.isNotEmpty) return id;
    }
    if (!kIsWeb && Platform.isIOS) {
      final id = await _resolveIdfv();
      if (id != null && id.isNotEmpty) return id;
    }
    return _loadOrCreateFallback();
  }

  Future<String?> _resolveAndroidId() async {
    try {
      if (_androidIdResolver != null) {
        final custom = await _androidIdResolver!();
        final n = custom?.trim().toLowerCase();
        if (n != null && n.isNotEmpty) return n;
      }
      final info = await _deviceInfo.androidInfo;
      final id = info.id.trim().toLowerCase();
      return id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _resolveIdfv() async {
    try {
      if (_idfvResolver != null) {
        final custom = await _idfvResolver!();
        final n = custom?.trim().toLowerCase();
        if (n != null && n.isNotEmpty) return n;
      }
      final info = await _deviceInfo.iosInfo;
      final id = info.identifierForVendor?.trim().toLowerCase();
      if (id == null || id.isEmpty) return null;
      return id;
    } catch (_) {
      return null;
    }
  }

  Future<String> _loadOrCreateFallback() async {
    try {
      final existing = await _secureStorage.read(key: _fallbackKey);
      if (existing != null && existing.isNotEmpty) return existing;
      final created =
          'fb-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}'
          '-${Object().hashCode.toRadixString(16)}';
      await _secureStorage.write(key: _fallbackKey, value: created);
      return created;
    } catch (_) {
      // 单测 / 无安全存储环境：进程内临时值（无法跨重装认旧）
      return 'fb-ephemeral-${DateTime.now().microsecondsSinceEpoch}';
    }
  }
}
