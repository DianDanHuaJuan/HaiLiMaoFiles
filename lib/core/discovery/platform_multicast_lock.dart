import 'dart:io';

import 'package:flutter/services.dart';

import '../common/app_logger.dart';
import 'discovery_service.dart' show MulticastLock;

/// Android MulticastLock 平台桥（Kotlin MulticastLockBridge 对侧）。
/// 非 Android 平台退化 Noop（Windows 版无需锁）。
class PlatformMulticastLock implements MulticastLock {
  static const _channel = MethodChannel('com.diubangwenjian/multicast_lock');

  @override
  Future<void> acquire() async {
    if (!Platform.isAndroid) return;
    try {
      final ok = await _channel.invokeMethod<bool>('acquire');
      AppLogger.log(
        'MulticastLock acquire',
        scope: 'lan_dbg',
        details: {'ok': ok},
      );
    } catch (e) {
      // 无 Wi-Fi 服务/权限异常：发现降级（组播可能收不到，配对仍可用）
      AppLogger.log(
        'MulticastLock acquire FAILED',
        scope: 'lan_dbg',
        error: e,
      );
    }
  }

  @override
  Future<void> release() async {
    if (!Platform.isAndroid) return;
    try {
      final ok = await _channel.invokeMethod<bool>('release');
      AppLogger.log(
        'MulticastLock release',
        scope: 'lan_dbg',
        details: {'ok': ok},
      );
    } catch (e) {
      AppLogger.log(
        'MulticastLock release FAILED',
        scope: 'lan_dbg',
        error: e,
      );
    }
  }
}
