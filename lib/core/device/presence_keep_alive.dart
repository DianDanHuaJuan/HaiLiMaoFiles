import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 统一前台保活门面（Kotlin PresenceKeepAliveBridge 对侧）。
///
/// 三态标记在原生侧合成单条常驻通知（transfer > nas > standby），
/// 服务内持有 WifiLock + PartialWakeLock（doc/后台保活改进优化方案.md
/// §4.1/§4.2）。用户点通知「停止保活」仅挂起 standby，传输/NAS 仍受保护。
class PresenceKeepAlive {
  PresenceKeepAlive._();

  static const _channel =
      MethodChannel('com.diubangwenjian/presence_keepalive');

  /// 待机在线保活：应用存续期间常驻（bootstrap 接入）。
  static Future<void> setStandby(bool enabled) =>
      _invoke('setStandby', {'enabled': enabled});

  /// 传输进行/结束（title/text 仅开启时需要）。
  static Future<void> setTransfer(
    bool enabled, {
    String? title,
    String? text,
  }) =>
      _invoke('setTransfer', {
        'enabled': enabled,
        'title': title,
        'text': text,
      });

  /// NAS 服务开关状态对齐。
  static Future<void> setNas(bool enabled) =>
      _invoke('setNas', {'enabled': enabled});

  /// 用户从通知栏手动停止后，重新恢复待机保活。
  static Future<void> reEnable() => _invoke('reEnable');

  /// 当前状态快照（standby/transfer/nas/userDisabled）。
  static Future<Map<String, bool>?> state() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('state');
      if (raw == null) return null;
      return raw.map((key, value) => MapEntry('$key', value == true));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _invoke(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } catch (_) {
      // 桥未注册（测试环境）等：忽略
    }
  }
}
