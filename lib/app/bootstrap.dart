import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/common/app_logger.dart';
import '../core/common/key_value_store.dart';
import 'app.dart';
import 'di/service_locator.dart';

/// Startup orchestration: bindings -> DI -> host -> runApp.
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  await configureDependencies(
    keyValueStore: KeyValueStore(sharedPreferences: prefs),
  );

  AppLogger.log(
    'bootstrap: starting host + discovery',
    scope: 'boot',
    details: {'hostPort': serviceLocator.hostPort},
  );

  // 常驻宿主：后台启动，不阻塞首帧
  unawaited(_startHostLogged());
  unawaited(
    serviceLocator.hostService().then((_) => serviceLocator.startDiscovery()),
  );
  serviceLocator.refreshPairedPeers();
  // 阶段 2.6a：预创建默认共享根（Documents/铥棒共享 或应用文档回退）
  unawaited(serviceLocator.storageRootStore().ensureCurrent());

  runApp(const DiuBangApp());
}

Future<void> _startHostLogged() async {
  try {
    final host = await serviceLocator.hostService();
    await host.start();
    final address = await serviceLocator.resolvedAddress;
    AppLogger.log(
      'bootstrap: host started',
      scope: 'boot',
      details: {
        'running': host.isRunning,
        'boundPort': host.boundPort,
        'address': address,
      },
    );
  } catch (error, st) {
    AppLogger.log(
      'bootstrap: host start FAILED',
      scope: 'boot',
      error: error,
      stackTrace: st,
    );
  }
}
