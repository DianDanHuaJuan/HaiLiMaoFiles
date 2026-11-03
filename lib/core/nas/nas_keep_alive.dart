import '../device/presence_keep_alive.dart';

/// NAS 开启期间前台保活：委托统一 [PresenceKeepAlive] NAS 态。
class NasKeepAlive {
  NasKeepAlive._();

  static Future<void> start() => PresenceKeepAlive.setNas(true);

  static Future<void> stop() => PresenceKeepAlive.setNas(false);

  /// 按开关状态对齐（冷启动恢复 / 开关变更）。
  static Future<void> sync(bool enabled) => PresenceKeepAlive.setNas(enabled);
}
