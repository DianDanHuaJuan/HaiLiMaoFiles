import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/common/key_value_store.dart';
import 'app.dart';
import 'di/service_locator.dart';

/// Startup orchestration: bindings -> DI -> host -> runApp.
/// 阶段 1：DI 后启动常驻宿主（配对端点 + TLS；日常认证走 Bearer）。
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  await configureDependencies(
    keyValueStore: KeyValueStore(sharedPreferences: prefs),
  );

  // 常驻宿主：后台启动，不阻塞首帧（失败不致命——配对不可用但 UI 可用）
  serviceLocator.hostService().then((host) => host.start());

  // 发现链路：宿主就绪后组播 announce + 在线聚合（失败不致命——
  // 在线状态缺失但配对/互传仍可用）
  serviceLocator.hostService().then((_) => serviceLocator.startDiscovery());

  // 已配对设备预载（概览/设备页首帧即有数据；后台执行不阻塞）
  serviceLocator.refreshPairedPeers();

  runApp(const DiuBangApp());
}
