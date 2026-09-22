import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

import '../common/key_value_store.dart';
import 'tls_certificate_manager.dart';

/// 本机身份自省（doc/02 core/identity：device_identity_service）。
/// 汇集：TLS 指纹（Device ID）、设备名、型号。
class DeviceIdentity {
  const DeviceIdentity({
    required this.fingerprint,
    required this.deviceName,
    required this.model,
    this.brand = '',
  });

  final String fingerprint;
  final String deviceName;
  final String model;
  final String brand;
}

class DeviceIdentityService {
  DeviceIdentityService({
    required this.certificateManager,
    KeyValueStore? keyValueStore,
  })  : _keyValueStore = keyValueStore,
        _deviceInfo = DeviceInfoPlugin();

  static const _kNameOverride = 'identity.name_override';

  /// 单项采集上限（平台通道无响应/极慢时兜底，不让概览卡永久等待）。
  static const _collectTimeout = Duration(seconds: 5);

  /// 指纹失败时最多再试几次（不把失败结果永久写进缓存）。
  static const _fingerprintAttempts = 3;

  final TlsCertificateManager certificateManager;
  final KeyValueStore? _keyValueStore;
  final DeviceInfoPlugin _deviceInfo;

  DeviceIdentity? _cached;
  String? _nameOverride;
  String? _cachedModel;
  String? _cachedBrand;
  String? _cachedDefaultName;

  /// 同步缓存视图（发现服务 announce 快照用；未就绪为 null）。
  DeviceIdentity? get cachedIdentity => _cached;

  /// 当前身份。指纹未就绪时不写入永久缓存，下次调用会重试。
  Future<DeviceIdentity> get identity async {
    if (_cached != null) return _cached!;

    final fingerprint = await _loadFingerprint();

    await _ensureDeviceInfo();
    _nameOverride ??= _keyValueStore?.getString(_kNameOverride);

    final identity = DeviceIdentity(
      fingerprint: fingerprint ?? 'unavailable',
      deviceName: _nameOverride ?? _cachedDefaultName ?? '未知设备',
      model: _cachedModel ?? 'unknown',
      brand: _cachedBrand ?? '',
    );

    // 只有拿到合法 Device ID 才缓存，避免把 unavailable 冻死一整次进程
    if (fingerprint != null) {
      _cached = identity;
    }
    return identity;
  }

  /// 强制下次重新采集指纹（例如证书刚写回后）。
  void invalidateCache() {
    _cached = null;
  }

  Future<String?> _loadFingerprint() async {
    for (var i = 0; i < _fingerprintAttempts; i++) {
      try {
        final fp = await certificateManager.fingerprint.timeout(
          _collectTimeout,
        );
        if (_isValidFingerprint(fp)) return fp;
      } catch (_) {}
    }
    return null;
  }

  Future<void> _ensureDeviceInfo() async {
    if (_cachedModel != null && _cachedDefaultName != null) return;
    try {
      final android = await _deviceInfo.androidInfo.timeout(_collectTimeout);
      _cachedModel = android.model;
      _cachedBrand = android.brand;
      _cachedDefaultName = '${android.brand} ${android.model}';
    } catch (_) {
      _cachedModel ??= 'unknown';
      _cachedBrand ??= '';
      _cachedDefaultName ??= '未知设备';
    }
  }

  static bool _isValidFingerprint(String fp) =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(fp);

  /// 改名（概览本机卡点击改名，04 §3.2；持久化到 KeyValueStore）。
  Future<void> rename(String newName) async {
    _nameOverride = newName;
    await _keyValueStore?.setString(_kNameOverride, newName);
    final old = _cached;
    if (old != null) {
      _cached = DeviceIdentity(
        fingerprint: old.fingerprint,
        deviceName: newName,
        model: old.model,
        brand: old.brand,
      );
    }
  }

  /// 服务端 SecurityContext 直通（宿主 bindSecure 用）。
  Future<SecurityContext> serverSecurityContext() =>
      certificateManager.serverSecurityContext();
}
