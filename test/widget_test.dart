import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:diubangwenjian/app/app.dart';
import 'package:diubangwenjian/app/bootstrap.dart';

void main() {
  testWidgets('App boots to device list placeholder', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await bootstrap();
    await tester.pumpWidget(const DiuBangApp());
    await tester.pumpAndSettle();

    expect(find.text('设备'), findsWidgets);
    expect(find.text('我的文件'), findsWidgets);
    expect(find.text('传输'), findsWidgets);
    expect(find.text('备份'), findsWidgets);
    expect(find.text('设置'), findsWidgets);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
