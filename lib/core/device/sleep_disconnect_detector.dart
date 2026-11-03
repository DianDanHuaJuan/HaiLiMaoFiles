import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';

import 'vendor_info.dart';

/// 熄屏断链检测（doc/后台保活改进优化方案.md §4.4(b)）。
///
/// paused（通常伴随熄屏）期间 Wi-Fi 从有到无、回前台又恢复 →
/// 大概率命中系统休眠断网策略。命中时置 [alert]，由根组件弹
/// 引导（仅荣耀/华为，每进程一次；其他机型不提示避免打扰）。
class SleepDisconnectDetector with WidgetsBindingObserver {
  SleepDisconnectDetector._();

  static final instance = SleepDisconnectDetector._();

  /// 命中一次即置 true；根组件消费后调 [consumeAlert] 复位。
  final ValueNotifier<bool> alert = ValueNotifier(false);

  bool _started = false;
  bool _wasWifi = false;
  bool _lostWhilePaused = false;
  bool _alertedOnce = false;
  AppLifecycleState _lifecycle = AppLifecycleState.resumed;
  AndroidVendor _vendor = AndroidVendor.other;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadVendor());
    unawaited(_snapshot());
    Connectivity().onConnectivityChanged.listen(_onConnectivity);
  }

  void consumeAlert() => alert.value = false;

  Future<void> _loadVendor() async {
    _vendor = (await VendorInfo.load()).vendor;
  }

  Future<void> _snapshot() async {
    try {
      final results = await Connectivity().checkConnectivity();
      _wasWifi = results.any((r) => r == ConnectivityResult.wifi);
    } catch (_) {}
  }

  void _onConnectivity(List<ConnectivityResult> results) {
    final wifi = results.any((r) => r == ConnectivityResult.wifi);
    if (!wifi && _wasWifi && _lifecycle != AppLifecycleState.resumed) {
      _lostWhilePaused = true;
    }
    _wasWifi = wifi;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _lifecycle = state;
      unawaited(_snapshot());
    } else if (state == AppLifecycleState.resumed) {
      final lost = _lostWhilePaused;
      _lostWhilePaused = false;
      _lifecycle = state;
      unawaited(_snapshot());
      if (lost && _shouldAlert()) {
        alert.value = true;
      }
    }
  }

  bool _shouldAlert() {
    if (_vendor != AndroidVendor.honor && _vendor != AndroidVendor.huawei) {
      return false;
    }
    if (_alertedOnce) return false;
    _alertedOnce = true;
    return true;
  }
}
