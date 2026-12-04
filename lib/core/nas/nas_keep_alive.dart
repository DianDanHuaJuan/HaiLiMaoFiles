import 'nas_runtime_foreground.dart';
import 'nas_runtime_ipc.dart';

/// NAS 开启期间：将 HTTP + 发现装入 FGS 后台 Engine（非空壳 Presence 通知）。
///
/// [releaseUiHost] / [restoreUiHost] 由 [ServiceLocator.init] 注入，避免循环 import。
class NasKeepAlive {
  NasKeepAlive._();

  static Future<void> Function()? releaseUiHost;
  static Future<void> Function()? restoreUiHost;

  static Future<void> start() => sync(true);

  static Future<void> stop() => sync(false);

  /// 按开关对齐：开 → FGS 运行时；关 → 停 FGS 并交回 UI 宿主。
  static Future<void> sync(bool enabled) async {
    if (enabled) {
      await NasRuntimeForeground.start(
        releaseUiHost: releaseUiHost ?? () async {},
      );
      // FGS 就绪后立刻要一帧在线表（避免 UI 空等下一次推送）。
      await NasRuntimeIpc.requestPresence();
    } else {
      await NasRuntimeForeground.stop(
        restoreUiHost: restoreUiHost ?? () async {},
      );
    }
  }
}
