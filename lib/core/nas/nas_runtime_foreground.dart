import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../common/app_logger.dart';
import '../device/presence_keep_alive.dart';
import 'nas_runtime_task_contract.dart';
import 'nas_runtime_task_handler.dart';

/// UI 侧：启停「NAS 拥有的」FGS 运行时（对标原 NAS Server ForegroundServiceDataSource）。
///
/// NAS 开启期间由此外的 FlutterEngine 持有 HTTP + 发现；Presence 待机壳让位，避免双 FGS。
class NasRuntimeForeground {
  NasRuntimeForeground._();

  static const _channelId = 'diubangwenjian_nas_runtime';
  static const _channelName = 'NAS 服务';
  static const _channelDescription = '保持 NAS 在熄屏后仍可被局域网访问';
  static const _pollInterval = Duration(milliseconds: 200);
  static const _startTimeout = Duration(seconds: 45);

  static Future<void> initialize() async {
    if (!Platform.isAndroid) return;
    // 每次重放 options：确保旧版写入的 stopWithTask prefs 被 remove，Manifest 才能生效。
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: _channelId,
        channelName: _channelName,
        channelDescription: _channelDescription,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        // 故意不传 stopWithTask（null → 插件 remove prefs 键）：
        // - Dart true 会装 TrackVisibilityUtils，切后台 onPause 即停服；
        // - Dart false 会挡住 Manifest，划掉反而走 RestartReceiver。
        // 划掉停服只靠 Manifest android:stopWithTask="true"。
        allowAutoRestart: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  static Future<bool> isRunning() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await FlutterForegroundTask.isRunningService;
    } catch (_) {
      return false;
    }
  }

  /// 启动 FGS 运行时，并等待后台 isolate 报告 running。
  ///
  /// [releaseUiHost]：由 UI 侧在调用前停掉本 isolate 的宿主/发现，避免双 bind。
  static Future<void> start({
    required Future<void> Function() releaseUiHost,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    await initialize();
    await releaseUiHost();

    // NAS FGS 独占前台服务位：放下 Presence 待机/NAS 壳。
    await PresenceKeepAlive.setStandby(false);
    await PresenceKeepAlive.setNas(false);
    await PresenceKeepAlive.setTransfer(false);

    if (await isRunning()) {
      await _waitForState(NasRuntimeTaskContract.stateRunning);
      return;
    }

    await _prepareLaunch();
    _ensureCallbackHandle();
    final result = await FlutterForegroundTask.startService(
      serviceId: NasRuntimeTaskHandler.serviceId,
      serviceTypes: const [ForegroundServiceTypes.specialUse],
      notificationTitle: 'NAS 服务启动中',
      notificationText: '正在拉起局域网共享…',
      notificationInitialRoute:
          NasRuntimeTaskHandler.notificationInitialRoute,
      notificationButtons: const [
        NotificationButton(
          id: NasRuntimeTaskContract.notificationStopButtonId,
          text: '停止',
        ),
      ],
      callback: nasRuntimeTaskStartCallback,
    );
    switch (result) {
      case ServiceRequestSuccess():
        break;
      case ServiceRequestFailure(:final error):
        throw Exception('Failed to start NAS FGS: $error');
    }
    await _waitForState(NasRuntimeTaskContract.stateRunning);
  }

  /// 停止 FGS；[restoreUiHost] 在 UI isolate 重新接管宿主/发现。
  static Future<void> stop({
    required Future<void> Function() restoreUiHost,
  }) async {
    if (kIsWeb || !Platform.isAndroid) {
      await restoreUiHost();
      return;
    }
    await initialize();
    if (await isRunning()) {
      try {
        await FlutterForegroundTask.stopService();
      } catch (e) {
        AppLogger.log('stop NAS FGS: $e', scope: 'nas_fgs');
      }
    }
    await _markStopped();
    await restoreUiHost();
    await PresenceKeepAlive.setStandby(true);
  }

  static Future<void> setTransferBusy({
    required bool busy,
    String title = '文件传输中',
    String text = '正在传输',
  }) async {
    if (!await isRunning()) return;
    FlutterForegroundTask.sendDataToTask(
      busy
          ? {
              'event': NasRuntimeTaskContract.eventTransferBusy,
              'title': title,
              'text': text,
            }
          : {'event': NasRuntimeTaskContract.eventTransferIdle},
    );
  }

  static void _ensureCallbackHandle() {
    final handle =
        ui.PluginUtilities.getCallbackHandle(nasRuntimeTaskStartCallback);
    if (handle == null) {
      throw StateError('NAS FGS callback handle unresolved');
    }
  }

  static Future<void> _prepareLaunch() async {
    await FlutterForegroundTask.saveData(
      key: NasRuntimeTaskContract.runtimeStateKey,
      value: NasRuntimeTaskContract.stateStarting,
    );
    await FlutterForegroundTask.removeData(
      key: NasRuntimeTaskContract.runtimeErrorKey,
    );
  }

  static Future<void> _markStopped() async {
    await FlutterForegroundTask.saveData(
      key: NasRuntimeTaskContract.runtimeStateKey,
      value: NasRuntimeTaskContract.stateStopped,
    );
    await FlutterForegroundTask.removeData(
      key: NasRuntimeTaskContract.runtimeErrorKey,
    );
  }

  static Future<void> _waitForState(String target) async {
    final deadline = DateTime.now().add(_startTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final state = await FlutterForegroundTask.getData<String>(
        key: NasRuntimeTaskContract.runtimeStateKey,
      );
      if (state == target) return;
      final err = await FlutterForegroundTask.getData<String>(
        key: NasRuntimeTaskContract.runtimeErrorKey,
      );
      if (err != null && err.isNotEmpty) {
        throw Exception(err);
      }
      if (!await isRunning() && state != target) {
        throw Exception(
          'NAS FGS stopped before ready (state=${state ?? 'unknown'})',
        );
      }
      await Future<void>.delayed(_pollInterval);
    }
    throw Exception('Timed out waiting for NAS FGS state=$target');
  }
}
