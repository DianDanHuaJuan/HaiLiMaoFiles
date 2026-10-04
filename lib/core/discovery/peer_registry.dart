import 'dart:async';

import '../common/app_logger.dart';
import '../identity/peer.dart';
import '../network/peer_address.dart';
import 'discovery_service.dart';

/// 在线设备视图（announce / 主动探活 + 超时判离线）。
class OnlinePeer {
  const OnlinePeer({
    required this.fingerprint,
    required this.name,
    required this.model,
    required this.address,
    required this.lastSeenMillis,
    this.nasService = false,
  });

  final String fingerprint;
  final String name;
  final String model;

  /// host:port（announce / ping 携带；仅作拨号地址线索）。
  final String address;

  final int lastSeenMillis;

  /// 对端是否开启 NAS 服务（announce / info caps）。
  final bool nasService;

  OnlinePeer copyWithSeen({
    required int millis,
    String? address,
    bool? nasService,
  }) =>
      OnlinePeer(
        fingerprint: fingerprint,
        name: name,
        model: model,
        address: address ?? this.address,
        lastSeenMillis: millis,
        nasService: nasService ?? this.nasService,
      );
}

/// 在线状态聚合 + 与 peers 表求交。
///
/// announce 只当线索；信任以 peer 表为准。
/// [markReachable] 供设备页按需 ping 探活写入在线视图。
class PeerRegistry {
  PeerRegistry({
    required this.pairedPeers,
    required Future<List<Peer>> Function() loadPeers,
    this.nowMillis,
  }) : _loadPeers = loadPeers;

  final Future<List<Peer>> Function() _loadPeers;
  final List<Peer> Function() pairedPeers;
  final int Function()? nowMillis;

  final Map<String, OnlinePeer> _online = {};
  final _onlineController =
      StreamController<List<OnlinePeer>>.broadcast();
  final _nearbyController =
      StreamController<List<OnlinePeer>>.broadcast();

  Stream<List<OnlinePeer>> get onlinePairedStream => _onlineController.stream;
  List<OnlinePeer> get onlinePaired => _snapshots(
        pairedPeers().map((p) => p.fingerprint).toSet(),
      );

  Stream<List<OnlinePeer>> get nearbyStream => _nearbyController.stream;
  List<OnlinePeer> get nearby => _snapshots(
        pairedPeers().map((p) => p.fingerprint).toSet(),
        excludePaired: false,
      )
          .where((o) => !pairedPeers()
              .map((p) => p.fingerprint)
              .toSet()
              .contains(o.fingerprint))
          .toList();

  /// 是否已在在线视图（announce 或近期 ping）。
  bool isOnline(String fingerprint) => _online.containsKey(fingerprint);

  void onAnnounce(AnnouncePayload payload) {
    final address = PeerAddress.format(payload.host, payload.port) ??
        '${payload.host}:${payload.port}';
    final paired = pairedPeers().any((p) => p.fingerprint == payload.fingerprint);
    if (paired) {
      // 已配对：announce 只刷新地址/名称/NAS 线索，不凭组播进在线表、不续命。
      final existing = _online[payload.fingerprint];
      if (existing == null) return;
      final next = existing.copyWithSeen(
        millis: existing.lastSeenMillis,
        address: address,
        nasService: payload.nas,
      );
      final meaningful = existing.address != next.address ||
          existing.name != payload.name ||
          existing.model != payload.model ||
          existing.nasService != next.nasService;
      if (!meaningful) return;
      _online[payload.fingerprint] = OnlinePeer(
        fingerprint: existing.fingerprint,
        name: payload.name,
        model: payload.model,
        address: next.address,
        lastSeenMillis: existing.lastSeenMillis,
        nasService: next.nasService,
      );
      _emit();
      return;
    }

    final now = _now();
    final existing = _online[payload.fingerprint];
    final next = OnlinePeer(
      fingerprint: payload.fingerprint,
      name: payload.name,
      model: payload.model,
      address: address,
      lastSeenMillis: now,
      nasService: payload.nas,
    );
    _online[payload.fingerprint] = next;
    // 仅 lastSeen 刷新不推 UI；集合/地址/名称/NAS 变化才 emit
    final meaningful = existing == null ||
        existing.address != next.address ||
        existing.name != next.name ||
        existing.model != next.model ||
        existing.nasService != next.nasService;
    if (existing == null) {
      AppLogger.log(
        'Discovery: nearby ${payload.name} '
        '(${payload.fingerprint.substring(0, 8)}…)',
        scope: 'discovery',
      );
    }
    if (meaningful) {
      _emit();
    }
  }

  /// 设备页按需 ping 成功：写入/刷新在线视图。
  void markReachable({
    required String fingerprint,
    required String name,
    required String model,
    required String address,
    bool? nasService,
  }) {
    final existing = _online[fingerprint];
    _online[fingerprint] = OnlinePeer(
      fingerprint: fingerprint,
      name: name,
      model: model,
      address: address,
      lastSeenMillis: _now(),
      nasService: nasService ?? existing?.nasService ?? false,
    );
    _emit();
  }

  /// 由 /api/v1/info caps 回写 NAS 能力（不改地址）。
  void markNasService(String fingerprint, bool enabled) {
    final existing = _online[fingerprint];
    if (existing == null || existing.nasService == enabled) return;
    _online[fingerprint] = existing.copyWithSeen(
      millis: existing.lastSeenMillis,
      nasService: enabled,
    );
    _emit();
  }

  /// ping 明确失败且当前仅靠陈旧线索时，可立即标离线（可选）。
  void markUnreachable(String fingerprint) {
    if (_online.remove(fingerprint) != null) {
      _emit();
    }
  }

  void sweepExpired() {
    final now = _now();
    final pairedFps = pairedPeers().map((p) => p.fingerprint).toSet();
    final expired = _online.entries
        .where((e) {
          final limit = pairedFps.contains(e.key)
              ? pairedOnlineGrace.inMilliseconds
              : offlineTimeout.inMilliseconds;
          return now - e.value.lastSeenMillis > limit;
        })
        .map((e) => e.key)
        .toList();
    if (expired.isEmpty) return;
    for (final fp in expired) {
      _online.remove(fp);
    }
    _emit();
  }

  Future<void> reloadPaired() async {
    await _loadPeers();
    _emit();
  }

  void _emit() {
    _onlineController.add(onlinePaired);
    _nearbyController.add(nearby);
  }

  List<OnlinePeer> _snapshots(
    Set<String> pairedFps, {
    bool excludePaired = true,
  }) {
    final list = _online.values
        .where(
          (o) => excludePaired ? pairedFps.contains(o.fingerprint) : true,
        )
        .toList()
      ..sort((a, b) => b.lastSeenMillis.compareTo(a.lastSeenMillis));
    return list;
  }

  int _now() =>
      nowMillis?.call() ?? DateTime.now().millisecondsSinceEpoch;

  void dispose() {
    _onlineController.close();
    _nearbyController.close();
  }
}
