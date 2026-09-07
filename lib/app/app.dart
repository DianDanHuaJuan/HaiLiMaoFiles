import 'package:flutter/material.dart';

import 'router/app_router.dart';
import 'theme/app_theme.dart';

/// Root widget of the app.
class DiuBangApp extends StatelessWidget {
  const DiuBangApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: '铥棒文件',
      theme: buildAppTheme(),
      routerConfig: buildAppRouter(),
      debugShowCheckedModeBanner: false,
    );
  }
}
