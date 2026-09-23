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
    // 设备页 ListView 懒构建：默认 800×600 视口下附近设备区在视口外
    // 不 build（空态文案断言找不到）——拉高视口让全内容入树
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const DiuBangApp());
    // 身份采集带超时兜底（VM 环境平台通道挂起）——指纹 3 次重试 × 5s
    // + 设备信息 5s，最长 20s；推进 fake 时钟越过全链路超时
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();

    // 三导航（决策 #16）：概览/设备/设置；无「连接」「文件」旧 Tab。
    // 底栏是自定义 _BottomNavigationBar（非 Material NavigationBar），
    // 概览 Tab 下「设备」精确文本唯一命中底栏项
    expect(find.text('概览'), findsWidgets);
    expect(find.text('设备'), findsWidgets);
    expect(find.text('设置'), findsWidgets);
    // 方案 A：「连接」是概览胶囊（正向特征），导航旧 Tab 已不存在
    expect(find.text('连接'), findsOneWidget);
    expect(find.text('文件'), findsNothing);

    // 概览本机卡（方案 A：VM 环境平台通道异常走服务层兜底值）
    expect(find.text('未知设备'), findsOneWidget); // deviceName 兜底
    expect(find.text('unknown'), findsOneWidget); // model 兜底（brand 空 → 副标题仅 model）
    expect(find.text('局域网 IP'), findsOneWidget); // IP 胶囊（无网卡选中）
    expect(find.text('内存'), findsOneWidget);
    expect(find.text('存储'), findsOneWidget);
    expect(find.text('暂无'), findsOneWidget); // 已连接空态引导

    // 切到设备 Tab（列表级，doc/04 §4.1）——底栏自定义组件，直接按文本命中。
    // 先泵一帧让设备页 build（identity 重新启动 3×5s 超时链），再推进时钟
    await tester.tap(find.text('设备'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();

    // 本机卡置顶常驻（identity 缓存：概览已加载，此处同名）+ 分区占位
    expect(find.text('未知设备'), findsWidgets);
    expect(find.text('已配对'), findsOneWidget);
    expect(find.text('附近设备'), findsOneWidget);

    // 顶栏「+」→ 配对弹层 idle 三入口（04 §4.2 状态机①）。
    // 设备页空态亦有「扫一扫/我的二维码/输密码」三入口 chip——文案重名，断 findsWidgets
    await tester.tap(find.byTooltip('配对'));
    await tester.pumpAndSettle();
    expect(find.text('添加设备'), findsOneWidget);
    expect(find.text('我的二维码'), findsWidgets);
    expect(find.text('扫一扫'), findsWidgets);
    expect(find.text('输入密码接入'), findsOneWidget);

    // 「输入密码接入」→ 密码表单（含返回）
    await tester.tap(find.text('输入密码接入'));
    await tester.pumpAndSettle();
    expect(find.text('配对密码'), findsOneWidget);
    expect(find.text('对方 IP 地址'), findsOneWidget);
    expect(find.text('端口'), findsOneWidget);
    expect(find.text('配对'), findsOneWidget);

    // 表单「返回」→ 回三入口（空态 chip 仍在，findsWidgets）
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(find.text('我的二维码'), findsWidgets);

    // 关闭弹层 → 回列表级
    await tester.tapAt(const Offset(50, 50)); // 点遮罩关闭
    await tester.pumpAndSettle();
    expect(find.text('添加设备'), findsNothing);

    // 附近设备区（发现流已接线）。VM 测试的 discovery 用真实 UDP socket——
    // 局域网内有真机跑 APP 时 nearby 非空：空态文案与「附近」pill 二选一，
    // 避免环境耦合
    expect(
      find.text('正在搜索附近设备…').evaluate().isNotEmpty ||
          find.text('附近').evaluate().isNotEmpty,
      isTrue,
    );

    // 点击本机卡 → /devices/self/files（self 保留字路由）
    await tester.tap(find.text('我的文件'));
    await tester.pumpAndSettle();
    expect(find.text('我的空间'), findsOneWidget); // self 特征标题
    expect(find.text('文件浏览建设中'), findsOneWidget);
    expect(find.text('阶段 4 接入四分类与缩略图'), findsOneWidget);
  });
}
