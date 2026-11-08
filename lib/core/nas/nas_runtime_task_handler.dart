import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/di/service_locator.dart';
import '../common/app_logger.dart';
import '../common/key_value_store.dart';
import '../discovery/peer_registry.dart';
import 'nas_runtime_task_contract.dart';

/// FGS 后台 Dart 入口：在独立 FlutterEngine 内拉起宿主 + 发现。
@pragma('vm:entry-point')
void nasRuntimeTaskStartCallback() {
  FlutterForegroundTask.setTaskHandler(NasRuntimeTaskHandler());
}

class NasRuntimeTaskHandler extends TaskHandler {
  static const int serviceId = 52444;
  static const String notificationInitialRoute = '/';

  bool _locatorReady = false;
  StreamSubscription<List<OnlinePeer>>? _onlineSub;
  StreamSubscription<List<OnlinePeer>>? _nearbySub;
  Timer? _presencePulse;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await _saveState(NasRuntimeTaskContract.stateStarting);
    await FlutterForegroundTask.removeData(
      key: NasRuntimeTaskContract.runtimeErrorKey,
    );

    try {
      WidgetsFlutterBinding.ensureInitialized();
      final prefs = await SharedPreferences.getInstance();
      await configureDependencies(
        keyValueStore: KeyValueStore(sharedPreferences: prefs),
      );
      _locatorReady = true;

      // 用户已关 NAS：不要空壳常驻。
      if (!serviceLocator.isNasServiceEnabled) {
        await _saveState(NasRuntimeTaskContract.stateStopped);
        await FlutterForegroundTask.stopService();
        return;
      }

      await serviceLocator.startNasOwnedRuntime();
      _bindPresencePush();
      await _saveState(NasRuntimeTaskContract.stateRunning);
      await _updateNotification(
        title: 'NAS 服务运行中',
        text: _runningText(),
      );
      FlutterForegroundTask.sendDataToMain({
        'event': NasRuntimeTaskContract.stateRunning,
      });
      _pushPresenceSnapshot();
    } catch (error, st) {
      AppLogger.log(
        'NAS FGS runtime start failed',
        scope: 'nas_fgs',
        error: error,
        stackTrace: st,
      );
      await _saveState(NasRuntimeTaskContract.stateError);
      await FlutterForegroundTask.saveData(
        key: NasRuntimeTaskContract.runtimeErrorKey,
        value: '$error',
      );
      if (_locatorReady) {
        await serviceLocator.stopNasOwnedRuntime();
      }
      await _updateNotification(
        title: 'NAS 启动失败',
        text: '$error',
      );
      FlutterForegroundTask.sendDataToMain({
        'event': NasRuntimeTaskContract.stateError,
        'error': '$error',
      });
      await FlutterForegroundTask.stopService();
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  void onNotificationButtonPressed(String id) {
    if (id == NasRuntimeTaskContract.notificationStopButtonId) {
      unawaited(_userTerminate(reason: 'notification_stop'));
    }
  }

  @override
  void onReceiveData(Object data) {
    unawaited(_onData(data));
  }

  /// 关 NAS / 通知停止 / 划掉（stopWithTask→onDestroy）共用：清开关并停服。
  Future<void> _userTerminate({required String reason}) async {
    if (_locatorReady) {
      try {
        if (serviceLocator.isNasServiceEnabled) {
          await serviceLocator.setNasServiceEnabled(false);
        }
        try {
          final host = await serviceLocator.pairingHostService();
          host.endDisplayRound();
        } catch (_) {}
        await serviceLocator.stopNasOwnedRuntime();
      } catch (e, st) {
        AppLogger.log(
          'user terminate cleanup failed',
          scope: 'nas_fgs',
          error: e,
          stackTrace: st,
        );
      }
    }
    FlutterForegroundTask.sendDataToMain({
      'event': NasRuntimeTaskContract.eventUserTerminated,
      'reason': reason,
    });
    await _saveState(NasRuntimeTaskContract.stateStopped);
    await FlutterForegroundTask.stopService();
  }

  Future<void> _onData(Object data) async {
    final map = _asMap(data);
    if (map == null) return;
    final event = '${map['event'] ?? ''}';
    if (event == NasRuntimeTaskContract.eventTransferBusy) {
      await _updateNotification(
        title: '${map['title'] ?? '文件传输中'}',
        text: '${map['text'] ?? '正在传输'}',
      );
      return;
    }
    if (event == NasRuntimeTaskContract.eventTransferIdle) {
      await _updateNotification(
        title: 'NAS 服务运行中',
        text: _runningText(),
      );
      return;
    }
    if (event == NasRuntimeTaskContract.eventBeginDisplayRound) {
      await _handleBeginDisplayRound(map);
      return;
    }
    if (event == NasRuntimeTaskContract.eventEndDisplayRound) {
      await _handleEndDisplayRound();
      return;
    }
    if (event == NasRuntimeTaskContract.eventAnnounceNow) {
      if (_locatorReady) {
        unawaited(() async {
          await serviceLocator.forceDiscoveryColdStart(
            reason: 'ipc_announce_now',
          );
          _pushPresenceSnapshot();
        }());
      }
      return;
    }
    if (event == NasRuntimeTaskContract.eventStopDiscoveryNetworkLost) {
      if (_locatorReady) {
        unawaited(serviceLocator.stopDiscoveryForNetworkLoss());
      }
      return;
    }
    if (event == NasRuntimeTaskContract.eventForceDiscoveryColdStart) {
      if (_locatorReady) {
        final throttled = map['throttled'] == true;
        unawaited(() async {
          await serviceLocator.forceDiscoveryColdStart(
            reason: 'ipc_force_cold_start',
            throttled: throttled,
          );
          _pushPresenceSnapshot();
        }());
      }
      return;
    }
    if (event == NasRuntimeTaskContract.eventProbeOfflinePaired) {
      if (_locatorReady) {
        unawaited(() async {
          await serviceLocator.probeOfflinePairedPeers();
          _pushPresenceSnapshot();
        }());
      }
      return;
    }
    if (event == NasRuntimeTaskContract.eventRequestPresence) {
      _pushPresenceSnapshot();
      return;
    }
    if (event == NasRuntimeTaskContract.eventSharedReplicaChanged) {
      if (!_locatorReady) return;
      final gen = (map['generation'] as num?)?.toInt() ?? 0;
      final reason = '${map['reason'] ?? ''}';
      unawaited(
        serviceLocator
            .sharedReplicaStore()
            .applyRemote(generation: gen, reason: reason)
            .catchError((Object e, StackTrace st) {
          AppLogger.log(
            'shared_replica_changed FGS apply failed',
            scope: 'nas_fgs',
            error: e,
            stackTrace: st,
          );
        }),
      );
      return;
    }
    if (event == NasRuntimeTaskContract.eventUnreadChanged) {
      if (!_locatorReady) return;
      final fp = '${map['fingerprint'] ?? ''}';
      final op = '${map['op'] ?? ''}';
      serviceLocator.chatUnreadStore().applyRemote(
            fingerprint: fp,
            op: op,
          );
      return;
    }
    if (event == NasRuntimeTaskContract.eventPeersDirty) {
      if (!_locatorReady) return;
      unawaited(
        serviceLocator.applyPeersDirty().catchError((Object e, StackTrace st) {
          AppLogger.log(
            'peers_dirty FGS apply failed',
            scope: 'nas_fgs',
            error: e,
            stackTrace: st,
          );
        }),
      );
      return;
    }
  }

  Future<void> _handleBeginDisplayRound(Map<String, dynamic> map) async {
    final requestId = '${map['requestId'] ?? ''}';
    if (!_locatorReady) {
      _replyDisplayRound(
        requestId: requestId,
        ok: false,
        error: 'NAS runtime not ready',
      );
      return;
    }
    try {
      await serviceLocator.refreshLocalAddress();
      final host = await serviceLocator.pairingHostService();
      final round = await host.beginDisplayRound();
      final p = round.payload;
      _replyDisplayRound(
        requestId: requestId,
        ok: true,
        password: round.password,
        expiresAtMs: round.expiresAt.millisecondsSinceEpoch,
        payload: {
          'version': p.version,
          'host': p.host,
          'port': p.port,
          'deviceName': p.deviceName,
          'model': p.model,
          'fingerprint': p.fingerprint,
          'ticket': p.ticket,
          'serverPublicKey': p.serverPublicKey,
          if (p.stableIdHash != null) 'stableIdHash': p.stableIdHash,
        },
      );
    } catch (e, st) {
      AppLogger.log(
        'FGS begin_display_round failed',
        scope: 'nas_fgs',
        error: e,
        stackTrace: st,
      );
      _replyDisplayRound(
        requestId: requestId,
        ok: false,
        error: '$e',
      );
    }
  }

  Future<void> _handleEndDisplayRound() async {
    if (!_locatorReady) return;
    try {
      final host = await serviceLocator.pairingHostService();
      host.endDisplayRound();
    } catch (e, st) {
      AppLogger.log(
        'FGS end_display_round failed',
        scope: 'nas_fgs',
        error: e,
        stackTrace: st,
      );
    }
  }

  void _replyDisplayRound({
    required String requestId,
    required bool ok,
    String? password,
    int? expiresAtMs,
    Map<String, Object?>? payload,
    String? error,
  }) {
    FlutterForegroundTask.sendDataToMain({
      'event': NasRuntimeTaskContract.eventDisplayRoundResult,
      'requestId': requestId,
      'ok': ok,
      'password': ?password,
      'expiresAtMs': ?expiresAtMs,
      'payload': ?payload,
      'error': ?error,
    });
  }

  void _bindPresencePush() {
    final registry = serviceLocator.peerRegistry();
    _onlineSub?.cancel();
    _nearbySub?.cancel();
    _presencePulse?.cancel();
    _onlineSub = registry.onlinePairedStream.listen((_) => _pushPresenceSnapshot());
    _nearbySub = registry.nearbyStream.listen((_) => _pushPresenceSnapshot());
    // 兜底推快照 + 周期自愈（eventAction=nothing，不能靠 onRepeat）。
    _presencePulse = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_healAndPushPresence());
    });

    // enroll 落库后通知 UI 刷 peers（FGS 侧 onPairingSettled 已跑完本 isolate）。
    serviceLocator.onFgsPairingSettled = (peer) async {
      FlutterForegroundTask.sendDataToMain({
        'event': NasRuntimeTaskContract.eventPairingSettled,
        'fingerprint': peer.fingerprint,
      });
      _pushPresenceSnapshot();
    };
  }

  /// 仅在发现不健康 / 地址丢失时 heal，避免每 3s 刷 announce。
  Future<void> _healAndPushPresence() async {
    if (!_locatorReady) return;
    try {
      final discovery = serviceLocator.discoveryService();
      final addr = serviceLocator.hostAddress;
      if (discovery.needsRebuild ||
          !discovery.isHealthy ||
          addr.isEmpty ||
          addr == '0.0.0.0') {
        AppLogger.log(
          'FGS heal discovery',
          scope: 'nas_fgs',
          details: {
            'needsRebuild': discovery.needsRebuild,
            'healthy': discovery.isHealthy,
            'host': addr,
            'online': serviceLocator.peerRegistry().onlinePaired.length,
          },
        );
        await serviceLocator.healDiscoveryAfterNetworkChange();
      }
    } catch (e, st) {
      AppLogger.log(
        'FGS heal pulse failed',
        scope: 'nas_fgs',
        error: e,
        stackTrace: st,
      );
    }
    _pushPresenceSnapshot();
  }

  void _pushPresenceSnapshot() {
    if (!_locatorReady) return;
    try {
      final registry = serviceLocator.peerRegistry();
      final online = registry.onlinePaired;
      final nearby = registry.nearby;
      final discoveryReady = serviceLocator.discoveryService().isHealthy;
      FlutterForegroundTask.sendDataToMain({
        'event': NasRuntimeTaskContract.eventPresenceSnapshot,
        'discoveryReady': discoveryReady,
        'online': registry.serializeOnlinePeers(online),
        'nearby': registry.serializeOnlinePeers(nearby),
      });
    } catch (e, st) {
      AppLogger.log(
        'push presence_snapshot failed',
        scope: 'nas_fgs',
        error: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _onlineSub?.cancel();
    _nearbySub?.cancel();
    _presencePulse?.cancel();
    _onlineSub = null;
    _nearbySub = null;
    _presencePulse = null;
    if (_locatorReady) {
      serviceLocator.onFgsPairingSettled = null;
      // Manifest stopWithTask：划掉任务会停服并进此处；若开关仍开则视为用户终止。
      // （切后台不会因 TrackVisibilityUtils 误进此处——Dart 未写 stopWithTask prefs。）
      try {
        if (!isTimeout && serviceLocator.isNasServiceEnabled) {
          await serviceLocator.setNasServiceEnabled(false);
          FlutterForegroundTask.sendDataToMain({
            'event': NasRuntimeTaskContract.eventUserTerminated,
            'reason': 'task_removed',
          });
        }
      } catch (_) {}
      try {
        final host = await serviceLocator.pairingHostService();
        host.endDisplayRound();
      } catch (_) {}
      await serviceLocator.stopNasOwnedRuntime();
    }
    await _saveState(NasRuntimeTaskContract.stateStopped);
    FlutterForegroundTask.sendDataToMain({
      'event': NasRuntimeTaskContract.stateStopped,
      'isTimeout': isTimeout,
    });
    _locatorReady = false;
  }

  String _runningText() {
    final addr = serviceLocator.hostAddress;
    final port = serviceLocator.hostPort;
    if (addr.isEmpty || addr == '0.0.0.0') {
      return '局域网文件共享已开启';
    }
    return 'https://$addr:$port';
  }

  Future<void> _updateNotification({
    required String title,
    required String text,
  }) async {
    await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
  }

  Future<void> _saveState(String state) async {
    await FlutterForegroundTask.saveData(
      key: NasRuntimeTaskContract.runtimeStateKey,
      value: state,
    );
  }

  Map<String, dynamic>? _asMap(Object data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) {
      return data.map((k, v) => MapEntry('$k', v));
    }
    return null;
  }
}
