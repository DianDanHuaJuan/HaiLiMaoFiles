import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';

import '../storage/local_system_stats.dart';

/// 本机基本信息（局域网 IP + 内存/存储）轻量采集刷新。
///
/// 见 `doc/基本信息采集刷新机制.md`：事件优先、可见才周期、失败保旧。
class LocalBasics extends ChangeNotifier with WidgetsBindingObserver {
  LocalBasics({
    required Future<String> Function() refreshAddress,
    required Future<LocalSystemStats> Function() readStats,
    required String Function() currentAddress,
    VoidCallback? onAddressChanged,
  })  : _refreshAddress = refreshAddress,
        _readStats = readStats,
        _currentAddress = currentAddress,
        _onAddressChanged = onAddressChanged;

  static const period = Duration(seconds: 30);

  final Future<String> Function() _refreshAddress;
  final Future<LocalSystemStats> Function() _readStats;
  final String Function() _currentAddress;
  final VoidCallback? _onAddressChanged;

  LocalSystemStats stats = LocalSystemStats.empty;

  int _attachCount = 0;
  bool _busy = false;
  bool _pending = false;
  bool _pendingStats = false;
  bool _pendingAddress = false;
  bool _started = false;
  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  AppLifecycleState _lifecycle = AppLifecycleState.resumed;

  bool get isAttached => _attachCount > 0;

  /// bootstrap 调用一次：生命周期 + Connectivity。
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _connectivitySub =
        Connectivity().onConnectivityChanged.listen((_) {
      unawaited(refresh(stats: false, address: true));
    });
  }

  /// 概览等页进入时调用（引用计数）。
  void attach() {
    _attachCount++;
    if (_attachCount == 1) {
      unawaited(refresh());
      _syncTimer();
    }
  }

  /// 页离开时调用。
  void detach() {
    if (_attachCount <= 0) return;
    _attachCount--;
    _syncTimer();
  }

  /// [stats] / [address] 可单独刷新；默认两块都刷。
  Future<void> refresh({
    bool stats = true,
    bool address = true,
  }) async {
    if (!stats && !address) return;
    if (_busy) {
      _pending = true;
      _pendingStats = _pendingStats || stats;
      _pendingAddress = _pendingAddress || address;
      return;
    }
    _busy = true;
    try {
      if (address) {
        final before = _currentAddress();
        final after = await _refreshAddress();
        if (after != before) {
          _onAddressChanged?.call();
        }
      }
      if (stats) {
        final next = await _readStats();
        final hasData =
            next.memTotalBytes > 0 || next.storageTotalBytes > 0;
        final hadData =
            this.stats.memTotalBytes > 0 || this.stats.storageTotalBytes > 0;
        if (hasData || !hadData) {
          this.stats = next;
        }
      }
      notifyListeners();
    } finally {
      _busy = false;
      if (_pending) {
        final s = _pendingStats;
        final a = _pendingAddress;
        _pending = false;
        _pendingStats = false;
        _pendingAddress = false;
        unawaited(refresh(stats: s, address: a));
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state == AppLifecycleState.resumed && _attachCount > 0) {
      unawaited(refresh());
    }
    _syncTimer();
  }

  void _syncTimer() {
    final active =
        _attachCount > 0 && _lifecycle == AppLifecycleState.resumed;
    if (active) {
      _timer ??= Timer.periodic(period, (_) {
        unawaited(refresh());
      });
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _timer?.cancel();
    _timer = null;
    unawaited(_connectivitySub?.cancel() ?? Future.value());
    _connectivitySub = null;
    super.dispose();
  }
}
