import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// NAS 开启期间 Android 前台保活（与互传 [TransferKeepAlive] 独立）。
class NasKeepAlive {
  NasKeepAlive._();

  static const _channel = MethodChannel('com.diubangwenjian/nas_keepalive');

  static Future<void> start({
    String title = 'NAS 服务运行中',
    String text = '局域网文件共享已开启',
  }) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('start', {
        'title': title,
        'text': text,
      });
    } catch (_) {
      // 非 Android / 桥未注册时忽略
    }
  }

  static Future<void> stop() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  /// 按开关状态对齐前台服务（冷启动恢复 / 开关变更）。
  static Future<void> sync(bool enabled) async {
    if (enabled) {
      await start();
    } else {
      await stop();
    }
  }
}
