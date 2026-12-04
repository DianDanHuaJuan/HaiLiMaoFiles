import '../device/presence_keep_alive.dart';
import '../nas/nas_runtime_foreground.dart';

/// 互传中前台保活：NAS FGS 运行时优先抬通知；否则走 Presence 传输态。
class TransferKeepAlive {
  TransferKeepAlive._();

  static Future<void> start({
    String title = '文件传输中',
    String text = '正在接收文件',
  }) async {
    if (await NasRuntimeForeground.isRunning()) {
      await NasRuntimeForeground.setTransferBusy(
        busy: true,
        title: title,
        text: text,
      );
      return;
    }
    await PresenceKeepAlive.setTransfer(true, title: title, text: text);
  }

  static Future<void> stop() async {
    if (await NasRuntimeForeground.isRunning()) {
      await NasRuntimeForeground.setTransferBusy(busy: false);
      return;
    }
    await PresenceKeepAlive.setTransfer(false);
  }
}
