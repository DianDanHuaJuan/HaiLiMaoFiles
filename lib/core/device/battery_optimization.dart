import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 保活引导：打开本应用详情（电池优化等）或厂商自启动设置。
class BatteryOptimization {
  BatteryOptimization._();

  static const _channel =
      MethodChannel('com.diubangwenjian/battery_optimization');

  /// 打开本应用系统详情页（优先 MIUI「应用管理」详情）。
  static Future<void> openAppDetails() async {
    if (kIsWeb || !Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openAppDetailsSettings');
  }

  /// 打开厂商自启动管理页；不可用时回退到 [openAppDetails]。
  static Future<void> openAutoStart() async {
    if (kIsWeb || !Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openAutoStartSettings');
  }
}
