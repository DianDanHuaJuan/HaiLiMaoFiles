import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 互传中 Android 前台保活（锁屏大文件）。
class TransferKeepAlive {
  static const _channel = MethodChannel('com.diubangwenjian/transfer_keepalive');

  static Future<void> start({
    String title = '文件传输中',
    String text = '正在接收文件',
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
}
