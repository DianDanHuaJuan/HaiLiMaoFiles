import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/common/key_value_store.dart';
import 'app.dart';
import 'di/service_locator.dart';

/// Startup orchestration: bindings -> DI -> runApp.
/// Later phases add host startup and UDP discovery here
/// (doc/02_编码规划_目录与命名.md §3.1).
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  await configureDependencies(
    keyValueStore: KeyValueStore(sharedPreferences: prefs),
  );

  runApp(const DiuBangApp());
}
