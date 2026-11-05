import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/common/app_logger.dart';
import '../core/common/key_value_store.dart';
import '../core/nas/nas_runtime_ipc.dart';
import 'di/service_locator.dart';

/// 启动编排：仅 A 档路径（bindings → prefs → 最小 DI）。
/// B/C/D 由 [scheduleDeferredStartup] 在首帧后执行；见 doc/启动项梳理与改进方案.md。
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    FlutterForegroundTask.initCommunicationPort();
    // UI Engine：接收 FGS 配对结果 / 在线快照（见 docs/FGS和UI双引擎交互策略.md）。
    NasRuntimeIpc.attach();
  }

  final prefs = await SharedPreferences.getInstance();
  await configureDependencies(
    keyValueStore: KeyValueStore(sharedPreferences: prefs),
  );

  AppLogger.log(
    'bootstrap: critical path ready',
    scope: 'boot',
    details: {'hostPort': serviceLocator.hostPort},
  );
}

/// 在 [runApp] 之后调用：等首帧结束再踢延后档，避免与首绘抢同一帧。
void scheduleDeferredStartup() {
  SchedulerBinding.instance.addPostFrameCallback((_) {
    unawaited(
      serviceLocator.runDeferredStartup().catchError((Object e, StackTrace st) {
        AppLogger.log(
          'deferred startup FAILED',
          scope: 'boot',
          error: e,
          stackTrace: st,
        );
      }),
    );
  });
}
