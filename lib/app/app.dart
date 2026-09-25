import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'router/app_router.dart';
import 'theme/app_theme.dart';

/// Root widget of the app.
class DiuBangApp extends StatelessWidget {
  const DiuBangApp({super.key});

  /// 进程内单例，避免根 rebuild 时重建整棵导航树。
  static final GoRouter router = buildAppRouter();

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: '铥棒文件',
      theme: buildAppTheme(),
      routerConfig: router,
      debugShowCheckedModeBanner: false,
    );
  }
}
