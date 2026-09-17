import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:diubangwenjian/app/app.dart';
import 'package:diubangwenjian/app/bootstrap.dart';

void main() {
  // sqflite 在 VM 测试环境无平台通道——切 ffi 工厂
  // （bootstrap → hostService → peerRepository → sqlite 链路需要）
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  // 单测试单 bootstrap：静态 MigrationRegistry/ServiceLocator 单例不支持
  // 进程内二次装配（宿主链路 fire-and-forget，二次 bootstrap 会撞已注册版本）
  testWidgets('3-tab shell, overview identity card, pairing sheet flow', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await bootstrap();
    await tester.pumpWidget(const DiuBangApp());
    // 身份采集带 5s 超时兜底（VM 环境平台通道挂起）——指纹与设备信息
    // 串行采集，各 5s，推进 fake 时钟越过双超时（10s+）
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();

    // 三导航（决策 #16）：概览/设备/设置；无「连接」「文件」旧 Tab
    expect(find.text('概览'), findsWidgets);
    expect(find.text('设备'), findsWidgets);
    expect(find.text('设置'), findsWidgets);
    expect(find.text('连接'), findsNothing);
    expect(find.text('文件'), findsNothing);

    // 概览本机卡（批次 E：真实身份接入——VM 环境平台通道异常走兜底值）
    expect(find.text('未知设备'), findsOneWidget); // device_info 兜底
    expect(find.text('型号'), findsOneWidget);
    expect(find.text('局域网 IP'), findsOneWidget);
    expect(find.text('内存'), findsOneWidget);
    expect(find.text('硬盘'), findsOneWidget);
    expect(find.text('尚无已连接设备'), findsOneWidget); // 空态引导

    // 切到设备 Tab（列表级，doc/04 §4.1）
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('设备'),
      ),
    );
    await tester.pumpAndSettle();

    // 本机卡置顶常驻（identity 缓存：概览已加载，此处同名）+ 分区占位
    expect(find.text('未知设备'), findsWidgets);
    expect(find.text('已配对设备'), findsOneWidget);
    expect(find.text('附近设备'), findsOneWidget);

    // 顶栏「+」→ 配对弹层 idle 三入口（04 §4.2 状态机①）
    await tester.tap(find.byTooltip('配对'));
    await tester.pumpAndSettle();
    expect(find.text('添加设备'), findsOneWidget);
    expect(find.text('我的二维码'), findsOneWidget);
    expect(find.text('扫一扫'), findsOneWidget);
    expect(find.text('输入密码接入'), findsOneWidget);

    // 「输入密码接入」→ 密码表单（含返回）
    await tester.tap(find.text('输入密码接入'));
    await tester.pumpAndSettle();
    expect(find.text('配对密码'), findsOneWidget);
    expect(find.text('对方 IP 地址'), findsOneWidget);
    expect(find.text('端口'), findsOneWidget);
    expect(find.text('配对'), findsOneWidget);

    // 表单「返回」→ 回三入口
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(find.text('我的二维码'), findsOneWidget);

    // 关闭弹层 → 回列表级
    await tester.tapAt(const Offset(50, 50)); // 点遮罩关闭
    await tester.pumpAndSettle();
    expect(find.text('添加设备'), findsNothing);

    // 附近设备区（发现流已接线：VM 环境无 UDP——空态引导文案）
    expect(find.text('正在搜索附近设备…'), findsOneWidget);

    // 点击本机卡 → /devices/self/files（self 保留字路由）
    await tester.tap(find.text('我的文件'));
    await tester.pumpAndSettle();
    expect(find.text('本机四分类浏览建设中（阶段 4）'), findsOneWidget);
  });
}
