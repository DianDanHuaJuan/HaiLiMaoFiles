import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/device/battery_optimization.dart';
import '../core/device/sleep_disconnect_detector.dart';
import '../core/discovery/discovery_foreground_guard.dart';
import '../core/tv/tv_shell_nav.dart';
import '../core/tv/tv_ui.dart';
import 'di/service_locator.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';
import 'ui/app_dialog.dart';
import 'ui/stable_keyboard_insets.dart';

/// Root widget of the app.
class HailimaoApp extends StatefulWidget {
  const HailimaoApp({super.key});

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  /// 进程内单例，避免根 rebuild 时重建整棵导航树。
  static final GoRouter router = buildAppRouter(navigatorKey: navigatorKey);

  @override
  State<HailimaoApp> createState() => _HailimaoAppState();
}

class _HailimaoAppState extends State<HailimaoApp> with WidgetsBindingObserver {
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    serviceLocator.discoveryAlert.addListener(_onDiscoveryAlert);
    SleepDisconnectDetector.instance.start();
    SleepDisconnectDetector.instance.alert.addListener(_onSleepDisconnect);
    // 首帧后再要存储权限：需要 Activity，且不与 bootstrap 抢启动。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_promptStorageOnFirstLaunch());
    });
  }

  Future<void> _promptStorageOnFirstLaunch() async {
    if (WidgetsBinding.instance.runtimeType
        .toString()
        .contains('TestWidgetsFlutterBinding')) {
      return;
    }
    try {
      await serviceLocator.permissionService().ensurePromptedOnFirstLaunch(
            serviceLocator.keyValueStore,
          );
    } catch (_) {
      // PermissionService 内部已打日志；此处吞掉避免拖垮根组件。
    }
  }

  @override
  void dispose() {
    SleepDisconnectDetector.instance.alert.removeListener(_onSleepDisconnect);
    serviceLocator.discoveryAlert.removeListener(_onDiscoveryAlert);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(serviceLocator.onAppResumed());
    } else if (state == AppLifecycleState.paused) {
      serviceLocator.onAppPaused();
    }
  }

  void _onDiscoveryAlert() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final result = serviceLocator.discoveryAlert.value;
      if (result == null || result.ok) return;
      if (serviceLocator.discoveryFailurePrompted) return;
      unawaited(_showDiscoveryFailure(result));
    });
  }

  /// 熄屏断链命中（荣耀/华为休眠断网策略）：一次性引导到保活设置页
  /// （doc/后台保活改进优化方案.md §4.4(b)）。
  void _onSleepDisconnect() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final detector = SleepDisconnectDetector.instance;
      if (!detector.alert.value) return;
      detector.consumeAlert();
      unawaited(_showSleepDisconnectGuide());
    });
  }

  Future<void> _showSleepDisconnectGuide() async {
    if (_dialogOpen) return;
    final nav = HailimaoApp.navigatorKey.currentState;
    final context = nav?.overlay?.context ?? nav?.context;
    if (context == null || !context.mounted) return;

    _dialogOpen = true;
    try {
      final openSettings = await AppDialog.confirm(
        context,
        title: '检测到熄屏后网络被断开',
        message: '这通常是厂商省电策略：熄屏后系统会休眠断网，'
            '期间其他设备无法向你发送文件。\n\n'
            '请在系统设置中开启「休眠时始终保持网络连接」'
            '（部分机型在 设置 → 电池 → 更多电池设置）。'
            '也可先进入本应用详情，从电池相关入口继续设置。',
        cancelLabel: '知道了',
        okLabel: '打开应用详情',
      );
      if (openSettings) {
        await BatteryOptimization.openAppDetails();
      }
    } finally {
      _dialogOpen = false;
    }
  }

  Future<void> _showDiscoveryFailure(DiscoveryEnsureResult result) async {
    if (_dialogOpen) return;
    final nav = HailimaoApp.navigatorKey.currentState;
    final context = nav?.overlay?.context ?? nav?.context;
    if (context == null || !context.mounted) return;
    if (WidgetsBinding.instance.runtimeType
        .toString()
        .contains('TestWidgetsFlutterBinding')) {
      return;
    }

    serviceLocator.markDiscoveryFailurePrompted();
    _dialogOpen = true;
    try {
      final noNetwork = result.status == DiscoveryEnsureStatus.noNetwork;
      final retry = await AppDialog.confirm(
        context,
        title: 'UDP 组播建立失败',
        message: noNetwork
            ? '当前没有可用的局域网地址。附近设备无法互相发现。请先连上 Wi‑Fi 后再试。已配对设备仍可能用上次地址连接。'
            : '附近设备可能无法互相发现（别人看不到你，你也可能扫不到附近）。已配对设备仍可能用上次地址连接。请检查 Wi‑Fi 后重试，或重启 APP。',
        cancelLabel: '知道了',
        okLabel: '再试',
      );
      if (retry) {
        await serviceLocator.retryDiscoveryAfterPrompt();
      }
    } finally {
      _dialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tv = TvUi.isTv;
    return MaterialApp.router(
      title: '海狸猫文件',
      theme: tv ? buildTvAppTheme() : buildAppTheme(),
      routerConfig: HailimaoApp.router,
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        Widget page = StableKeyboardInsets(
          child: child ?? const SizedBox.shrink(),
        );
        if (tv) {
          page = Dpad(
            // 内容页在 Navigator FocusScope 内，左键 leave 找不到侧栏；
            // 撞墙时桥接回 TvShell 侧栏。
            onBlockedMove: (direction) {
              if (direction == TraversalDirection.left) {
                TvShellNavBridge.requestSideNavFocus();
              }
            },
            theme: const DpadThemeData(
              effects: [
                DpadScaleEffect(scale: 1.03),
                DpadBorderEffect(
                  width: 2,
                  color: Color(0xFF3D8A5A),
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                ),
              ],
            ),
            child: page,
          );
        }
        return page;
      },
    );
  }
}
