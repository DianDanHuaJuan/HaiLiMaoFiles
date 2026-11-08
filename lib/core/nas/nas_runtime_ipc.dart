import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../common/app_logger.dart';
import '../discovery/peer_registry.dart';
import '../pairing/pairing_payload.dart';
import '../pairing/pairing_services.dart';
import 'nas_runtime_foreground.dart';
import 'nas_runtime_task_contract.dart';

/// UI ↔ NAS FGS 薄 IPC（配对轮次 + 在线快照）。
///
/// NAS OFF 时不要走本类；见 docs/FGS和UI双引擎交互策略.md。
class NasRuntimeIpc {
  NasRuntimeIpc._();

  static bool _attached = false;
  static final _pending = <String, Completer<Map<String, dynamic>>>{};
  static final _rand = Random();

  static const _requestTimeout = Duration(seconds: 12);

  /// 由 ServiceLocator 注入：应用 FGS 在线快照。
  static void Function(List<OnlinePeer> peers)? applyPresenceSnapshot;

  /// 由 ServiceLocator 注入：FGS enroll 落库后刷新 UI peers。
  static Future<void> Function(String fingerprint)? onPairingSettled;

  /// 由 ServiceLocator 注入：用户终止 NAS（通知停止 / 划掉）后刷 UI 开关。
  static Future<void> Function(String reason)? onUserTerminated;

  /// 冷总线：对侧 SharedReplica generation 变更。
  static Future<void> Function(int generation, String reason)?
      onSharedReplicaChanged;

  /// 热总线：未读增量。
  static void Function(String fingerprint, String op)? onUnreadChanged;

  /// 热总线：peers 名册需重载。
  static Future<void> Function()? onPeersDirty;

  /// 在 UI bootstrap 挂一次；可重复调用。
  static void attach() {
    if (kIsWeb || _attached) return;
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    _attached = true;
  }

  static void detach() {
    if (!_attached) return;
    FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    _attached = false;
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('NAS IPC detached'));
      }
    }
    _pending.clear();
  }

  /// NAS FGS 是否持有宿主（UI 应用此判断分流配对/发现）。
  static Future<bool> get ownsRuntime => NasRuntimeForeground.isRunning();

  /// 在 FGS 内开启展示轮次；失败抛异常。
  static Future<PairingDisplayRound> beginDisplayRound() async {
    final map = await _request({
      'event': NasRuntimeTaskContract.eventBeginDisplayRound,
    });
    if (map['ok'] != true) {
      throw StateError('${map['error'] ?? 'begin_display_round failed'}');
    }
    final payloadMap = map['payload'];
    if (payloadMap is! Map) {
      throw StateError('display_round missing payload');
    }
    final payload = _payloadFromMap(payloadMap);
    final password = '${map['password'] ?? ''}';
    final expiresAtMs = (map['expiresAtMs'] as num?)?.toInt();
    if (password.isEmpty || expiresAtMs == null) {
      throw StateError('display_round missing password/expiry');
    }
    return PairingDisplayRound(
      payload: payload,
      password: password,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expiresAtMs),
    );
  }

  static Future<void> endDisplayRound() async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventEndDisplayRound,
    });
  }

  static Future<void> announceNow() async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventAnnounceNow,
    });
  }

  static Future<void> requestPresence() async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventRequestPresence,
    });
  }

  static Future<void> stopDiscoveryNetworkLost() async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventStopDiscoveryNetworkLost,
    });
  }

  /// [throttled]：回前台节流冷启；网卡恢复等应传 false。
  static Future<void> forceDiscoveryColdStart({bool throttled = false}) async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventForceDiscoveryColdStart,
      'throttled': throttled,
    });
  }

  static Future<void> probeOfflinePaired() async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventProbeOfflinePaired,
    });
  }

  /// UI → FGS：热未读增量。
  static Future<void> publishUnreadDelta({
    required String fingerprint,
    required String op,
  }) async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventUnreadChanged,
      'fingerprint': fingerprint,
      'op': op,
    });
  }

  /// UI → FGS：peers 名册脏（解绑等）。
  static Future<void> publishPeersDirty() async {
    if (!await ownsRuntime) return;
    FlutterForegroundTask.sendDataToTask({
      'event': NasRuntimeTaskContract.eventPeersDirty,
    });
  }

  static Future<Map<String, dynamic>> _request(
    Map<String, Object?> body,
  ) async {
    if (!await ownsRuntime) {
      throw StateError('NAS FGS not running');
    }
    final requestId = _newRequestId();
    final completer = Completer<Map<String, dynamic>>();
    _pending[requestId] = completer;
    FlutterForegroundTask.sendDataToTask({
      ...body,
      'requestId': requestId,
    });
    try {
      return await completer.future.timeout(_requestTimeout);
    } on TimeoutException {
      _pending.remove(requestId);
      throw TimeoutException('NAS IPC timeout: ${body['event']}');
    }
  }

  static String _newRequestId() =>
      '${DateTime.now().millisecondsSinceEpoch}_${_rand.nextInt(1 << 32)}';

  static void _onTaskData(Object data) {
    final map = _asMap(data);
    if (map == null) return;
    final event = '${map['event'] ?? ''}';

    if (event == NasRuntimeTaskContract.eventDisplayRoundResult) {
      final id = '${map['requestId'] ?? ''}';
      final c = _pending.remove(id);
      if (c != null && !c.isCompleted) {
        c.complete(map);
      }
      return;
    }

    if (event == NasRuntimeTaskContract.eventPresenceSnapshot) {
      _dispatchPresence(map);
      return;
    }

    if (event == NasRuntimeTaskContract.eventPairingSettled) {
      final fp = '${map['fingerprint'] ?? ''}';
      final hook = onPairingSettled;
      if (hook != null) {
        unawaited(
          hook(fp).catchError((Object e, StackTrace st) {
            AppLogger.log(
              'pairing_settled UI hook failed',
              scope: 'nas_ipc',
              error: e,
              stackTrace: st,
            );
          }),
        );
      }
      return;
    }

    if (event == NasRuntimeTaskContract.eventUserTerminated) {
      final reason = '${map['reason'] ?? ''}';
      final hook = onUserTerminated;
      if (hook != null) {
        unawaited(
          hook(reason).catchError((Object e, StackTrace st) {
            AppLogger.log(
              'user_terminated UI hook failed',
              scope: 'nas_ipc',
              error: e,
              stackTrace: st,
            );
          }),
        );
      }
      return;
    }

    if (event == NasRuntimeTaskContract.eventSharedReplicaChanged) {
      final gen = (map['generation'] as num?)?.toInt() ?? 0;
      final reason = '${map['reason'] ?? ''}';
      final hook = onSharedReplicaChanged;
      if (hook != null) {
        unawaited(
          hook(gen, reason).catchError((Object e, StackTrace st) {
            AppLogger.log(
              'shared_replica_changed UI hook failed',
              scope: 'nas_ipc',
              error: e,
              stackTrace: st,
            );
          }),
        );
      }
      return;
    }

    if (event == NasRuntimeTaskContract.eventUnreadChanged) {
      final fp = '${map['fingerprint'] ?? ''}';
      final op = '${map['op'] ?? ''}';
      onUnreadChanged?.call(fp, op);
      return;
    }

    if (event == NasRuntimeTaskContract.eventPeersDirty) {
      final hook = onPeersDirty;
      if (hook != null) {
        unawaited(
          hook().catchError((Object e, StackTrace st) {
            AppLogger.log(
              'peers_dirty UI hook failed',
              scope: 'nas_ipc',
              error: e,
              stackTrace: st,
            );
          }),
        );
      }
      return;
    }
  }

  static void _dispatchPresence(Map<String, dynamic> map) {
    final hook = applyPresenceSnapshot;
    if (hook == null) return;
    try {
      final online = _peersFromList(map['online']);
      final nearby = _peersFromList(map['nearby']);
      final discoveryReady = map['discoveryReady'] == true;
      final empty = online.isEmpty && nearby.isEmpty;
      // 发现未就绪的空快照不覆盖 UI（避免 FGS 启动瞬间洗白列表）。
      if (!discoveryReady && empty) return;
      final byFp = <String, OnlinePeer>{};
      for (final p in [...online, ...nearby]) {
        byFp[p.fingerprint] = p;
      }
      hook(byFp.values.toList());
    } catch (e, st) {
      AppLogger.log(
        'apply presence_snapshot failed',
        scope: 'nas_ipc',
        error: e,
        stackTrace: st,
      );
    }
  }

  static List<OnlinePeer> _peersFromList(Object? raw) {
    if (raw is! List) return const [];
    final out = <OnlinePeer>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final m = item.map((k, v) => MapEntry('$k', v));
      final fp = '${m['fingerprint'] ?? ''}';
      if (fp.isEmpty) continue;
      out.add(
        OnlinePeer(
          fingerprint: fp,
          name: '${m['name'] ?? ''}',
          brand: '${m['brand'] ?? ''}',
          model: '${m['model'] ?? ''}',
          emoji: '${m['emoji'] ?? ''}',
          address: '${m['address'] ?? ''}',
          lastSeenMillis: (m['lastSeenMillis'] as num?)?.toInt() ?? 0,
          nasService: m['nasService'] == true,
        ),
      );
    }
    return out;
  }

  static PairingPayload _payloadFromMap(Map raw) {
    final m = raw.map((k, v) => MapEntry('$k', v));
    return PairingPayload(
      version:
          (m['version'] as num?)?.toInt() ?? PairingPayload.supportedVersion,
      host: '${m['host'] ?? ''}',
      port: (m['port'] as num?)?.toInt() ?? 0,
      deviceName: '${m['deviceName'] ?? ''}',
      model: '${m['model'] ?? ''}',
      fingerprint: '${m['fingerprint'] ?? ''}',
      ticket: '${m['ticket'] ?? ''}',
      serverPublicKey: '${m['serverPublicKey'] ?? ''}',
      stableIdHash: m['stableIdHash'] == null || '${m['stableIdHash']}' == ''
          ? null
          : '${m['stableIdHash']}',
    );
  }

  static Map<String, dynamic>? _asMap(Object data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) {
      return data.map((k, v) => MapEntry('$k', v));
    }
    return null;
  }
}
