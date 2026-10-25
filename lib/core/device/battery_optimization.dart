import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 打开本应用系统详情页，供用户手动关闭电池优化等。
class BatteryOptimization {
  BatteryOptimization._();

  static const _channel =
      MethodChannel('com.diubangwenjian/battery_optimization');

  static Future<void> openAppDetails() async {
    if (kIsWeb || !Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openAppDetailsSettings');
  }
}
