import '../device/presence_keep_alive.dart';

/// 互传中前台保活：委托统一 [PresenceKeepAlive] 传输态。
class TransferKeepAlive {
  TransferKeepAlive._();

  static Future<void> start({
    String title = '文件传输中',
    String text = '正在接收文件',
  }) =>
      PresenceKeepAlive.setTransfer(true, title: title, text: text);

  static Future<void> stop() => PresenceKeepAlive.setTransfer(false);
}
