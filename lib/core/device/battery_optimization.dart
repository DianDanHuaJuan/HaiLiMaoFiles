import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 电池优化引导（doc/后台保活改进优化方案.md §4.3）：
/// 检测豁免状态 / 系统一键豁免弹窗 / 打开应用详情页 / 电池设置页。
class BatteryOptimization {
  BatteryOptimization._();

  static const _channel =
      MethodChannel('com.diubangwenjian/battery_optimization');

  /// 当前是否已豁免电池优化（非 Android / 失败返回 null）。
  static Future<bool?> isIgnoring() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<bool>('isIgnoring');
    } on PlatformException {
      return null;
    }
  }

  /// 系统一键豁免弹窗（返回 false 表示被 ROM 屏蔽、已回退应用详情页）。
  static Future<bool?> requestIgnore() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<bool>('requestIgnore');
    } on PlatformException {
      return null;
    }
  }

  /// 打开电池相关设置页（厂商 action 逐个尝试，回退设置首页）。
  static Future<void> openBatterySaverSettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('openBatterySaverSettings');
    } catch (_) {}
  }

  /// 打开本应用系统详情页，供用户手动关闭电池优化等。
  static Future<void> openAppDetails() async {
    if (kIsWeb || !Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openAppDetailsSettings');
  }
}
