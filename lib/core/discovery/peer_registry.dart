import 'dart:async';

import '../common/app_logger.dart';
import '../identity/peer.dart';
import 'discovery_service.dart';

/// 在线设备视图（announce 聚合 + 90s 超时判离线）。
class OnlinePeer {
  const OnlinePeer({
    required this.fingerprint,
    required this.name,
    required this.model,
    required this.address,
    required this.lastSeenMillis,
  });

  final String fingerprint;
  final String name;
  final String model;

  /// host:port（announce 携带；仅作拨号地址线索）。
  final String address;

  /// 最近一次收到 announce 的时刻（超时判离线依据）。
  final int lastSeenMillis;

  OnlinePeer copyWithSeen({required int millis, String? address}) =>
      OnlinePeer(
        fingerprint: fingerprint,
        name: name,
        model: model,
        address: address ?? this.address,
        lastSeenMillis: millis,
      );
}

/// 在线状态聚合 + 与 peers 表求交（doc/02 core/discovery：
/// peer_registry——announce 只当线索，信任以 peer 表为准）。
///
/// 输出流：已配对且在线的设备列表（设备页绿点、interact 页地址线索）。
/// announce 来自未配对设备 → 进「附近设备」线索流（供 UI 提示配对，
/// 但不自动信任）。
class PeerRegistry {
  PeerRegistry({
    required this.pairedPeers,
    required Future<List<Peer>> Function() loadPeers,
    this.nowMillis,
  }) : _loadPeers = loadPeers;

  /// peers 表快照读取（配对/吊销后外部调 [reloadPaired]）。
  final Future<List<Peer>> Function() _loadPeers;

  /// 已配对指纹集合来源（Stream 消费侧合并流的替代：拉取式快照注入）。
  /// 阶段 1：serviceLocator.pairedPeers ValueNotifier 的 value。
  final List<Peer> Function() pairedPeers;

  final int Function()? nowMillis;

  final Map<String, OnlinePeer> _online = {};
  final _onlineController =
      StreamController<List<OnlinePeer>>.broadcast();
  final _nearbyController =
      StreamController<List<OnlinePeer>>.broadcast();

  /// 已配对且在线（设备页已配对区绿点）。
  Stream<List<OnlinePeer>> get onlinePairedStream => _onlineController.stream;
  List<OnlinePeer> get onlinePaired => _snapshots(
      pairedPeers().map((p) => p.fingerprint).toSet());

  /// 未配对但活跃 announce（设备页「附近设备」区线索）。
  Stream<List<OnlinePeer>> get nearbyStream => _nearbyController.stream;
  List<OnlinePeer> get nearby => _snapshots(
      pairedPeers().map((p) => p.fingerprint).toSet(),
      excludePaired: false,
    ).where((o) => !pairedPeers().map((p) => p.fingerprint).toSet()
        .contains(o.fingerprint)).toList();

  /// 汇报收到远端 announce（DiscoveryService.announceStream 接线）。
  void onAnnounce(AnnouncePayload payload) {
    final now = _now();
    final existing = _online[payload.fingerprint];
    _online[payload.fingerprint] = OnlinePeer(
      fingerprint: payload.fingerprint,
      name: payload.name,
      model: payload.model,
      address: '${payload.host}:${payload.port}',
      lastSeenMillis: now,
    );
    if (existing == null) {
      AppLogger.log(
        'Discovery: peer online ${payload.name} '
        '(${payload.fingerprint.substring(0, 8)}…)',
        scope: 'discovery',
      );
    }
    _emit();
  }

  /// 周期扫描超时离线（宿主 tick 驱动；间隔 = announceInterval）。
  void sweepExpired() {
    final now = _now();
    final expired = _online.entries
        .where((e) => now - e.value.lastSeenMillis > offlineTimeout.inMilliseconds)
        .map((e) => e.key)
        .toList();
    if (expired.isEmpty) return;
    for (final fp in expired) {
      _online.remove(fp);
    }
    _emit();
  }

  /// 配对/吊销后重载 peers 快照（交集口径变化即重发）。
  Future<void> reloadPaired() async {
    await _loadPeers();
    _emit();
  }

  void _emit() {
    _onlineController.add(onlinePaired);
    _nearbyController.add(nearby);
  }

  List<OnlinePeer> _snapshots(Set<String> pairedFps, {bool excludePaired = true}) {
    final list = _online.values
        .where((o) =>
            excludePaired ? pairedFps.contains(o.fingerprint) : true)
        .toList()
      ..sort((a, b) => b.lastSeenMillis.compareTo(a.lastSeenMillis));
    return list;
  }

  int _now() =>
      nowMillis?.call() ??
      DateTime.now().millisecondsSinceEpoch;

  void dispose() {
    _onlineController.close();
    _nearbyController.close();
  }
}
