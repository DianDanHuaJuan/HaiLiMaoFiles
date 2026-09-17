import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

import '../common/key_value_store.dart';
import 'tls_certificate_manager.dart';

/// 本机身份自省（doc/02 core/identity：device_identity_service）。
/// 汇集：TLS 指纹（Device ID）、设备名、型号；IP 采集在阶段 2 接入
/// （依赖 UDP announce 所用网卡）。
class DeviceIdentity {
  const DeviceIdentity({
    required this.fingerprint,
    required this.deviceName,
    required this.model,
  });

  final String fingerprint;
  final String deviceName;
  final String model;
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

  final TlsCertificateManager certificateManager;
  final KeyValueStore? _keyValueStore;
  final DeviceInfoPlugin _deviceInfo;

  DeviceIdentity? _cached;
  String? _nameOverride; // 用户改名（批次 E：KeyValueStore 持久化）

  /// 同步缓存视图（发现服务 announce 快照用；未采集为 null）。
  DeviceIdentity? get cachedIdentity => _cached;

  /// 当前身份（首次调用采集并缓存）。
  Future<DeviceIdentity> get identity async {
    if (_cached != null) return _cached!;

    // 指纹采集失败/超时（安全存储无响应等）不阻塞身份可用性——
    // 显示兜底值而非永久等待；宿主链路各自持有失败语义
    String fingerprint = 'unavailable';
    try {
      fingerprint = await certificateManager.fingerprint
          .timeout(_collectTimeout);
    } catch (_) {}

    String model = 'unknown';
    String defaultName = '未知设备';
    try {
      final android = await _deviceInfo.androidInfo.timeout(_collectTimeout);
      model = android.model;
      defaultName = '${android.brand} ${android.model}';
    } catch (_) {
      // 采集失败不阻塞身份可用性（模拟器/测试环境）
    }

    _nameOverride ??= _keyValueStore?.getString(_kNameOverride);

    _cached = DeviceIdentity(
      fingerprint: fingerprint,
      deviceName: _nameOverride ?? defaultName,
      model: model,
    );
    return _cached!;
  }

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
      );
    }
  }

  /// 服务端 SecurityContext 直通（宿主 bindSecure 用）。
  Future<SecurityContext> serverSecurityContext() =>
      certificateManager.serverSecurityContext();
}
