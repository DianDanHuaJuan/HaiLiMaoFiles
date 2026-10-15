import 'dart:async';

import '../common/app_logger.dart';
import '../common/resume_diag_log.dart'; // RESUME-DIAG
import '../identity/peer.dart';
import '../network/peer_address.dart';
import 'discovery_service.dart';

/// 在线设备视图（仅 UDP announce + 超时判离线）。
class OnlinePeer {
  const OnlinePeer({
    required this.fingerprint,
    required this.name,
    required this.model,
    required this.address,
    required this.lastSeenMillis,
    this.brand = '',
    this.emoji = '',
    this.nasService = false,
  });

  final String fingerprint;
  final String name;
  final String brand;
  final String model;
  final String emoji;

  /// host:port（announce 携带；仅作拨号地址线索）。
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
        brand: brand,
        model: model,
        emoji: emoji,
        address: address ?? this.address,
        lastSeenMillis: millis,
        nasService: nasService ?? this.nasService,
      );
}

/// 在线状态聚合：UDP announce 续命；与 peers 表求交得到已配对在线。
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

  /// 是否已在在线视图（近期 UDP announce）。
  bool isOnline(String fingerprint) => _online.containsKey(fingerprint);

  void onAnnounce(AnnouncePayload payload) {
    final address = PeerAddress.format(payload.host, payload.port) ??
        '${payload.host}:${payload.port}';
    final now = _now();
    final existing = _online[payload.fingerprint];
    final next = OnlinePeer(
      fingerprint: payload.fingerprint,
      name: payload.name,
      brand: payload.brand,
      model: payload.model,
      emoji: payload.emoji,
      address: address,
      lastSeenMillis: now,
      nasService: payload.nas,
    );
    _online[payload.fingerprint] = next;
    final meaningful = existing == null ||
        existing.address != next.address ||
        existing.name != next.name ||
        existing.brand != next.brand ||
        existing.model != next.model ||
        existing.emoji != next.emoji ||
        existing.nasService != next.nasService;
    if (existing == null) {
      AppLogger.log(
        'Discovery: seen ${payload.name} '
        '(${payload.fingerprint.substring(0, 8)}…)',
        scope: 'discovery',
      );
    }
    if (ResumeDiag.isHot) {
      ResumeDiag.log('peer.announce.seen', {
        'fp': ResumeDiag.shortFp(payload.fingerprint),
        'nas': payload.nas,
        'paired': pairedPeers().any((p) => p.fingerprint == payload.fingerprint),
      });
    }
    if (meaningful) {
      _emit();
    }
  }

  /// 本地注入在线（配对刚完成等）；续命仍只靠后续 announce。
  void markReachable({
    required String fingerprint,
    required String name,
    required String model,
    required String address,
    String brand = '',
    String emoji = '',
    bool? nasService,
  }) {
    final existing = _online[fingerprint];
    _online[fingerprint] = OnlinePeer(
      fingerprint: fingerprint,
      name: name,
      brand: brand.isNotEmpty ? brand : (existing?.brand ?? ''),
      model: model,
      emoji: emoji.isNotEmpty ? emoji : (existing?.emoji ?? ''),
      address: address,
      lastSeenMillis: _now(),
      nasService: nasService ?? existing?.nasService ?? false,
    );
    ResumeDiag.log('peer.online.reachable', {
      'fp': ResumeDiag.shortFp(fingerprint),
      'addr': address,
      'wasInTable': existing != null,
    });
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

  /// 吊销 / 指纹被替代时立刻从在线表拿掉（不经过 10s 超时）。
  void markUnreachable(String fingerprint) {
    if (_online.remove(fingerprint) != null) {
      ResumeDiag.log('peer.online.unreachable', {
        'fp': ResumeDiag.shortFp(fingerprint),
      });
      _emit();
    }
  }

  void sweepExpired() {
    final now = _now();
    final expired = _online.entries
        .where(
          (e) => now - e.value.lastSeenMillis >= offlineTimeout.inMilliseconds,
        )
        .map((e) => e.key)
        .toList();
    if (expired.isEmpty) return;
    ResumeDiag.log('peer.online.sweep', {
      'fps': expired.map(ResumeDiag.shortFp).join(','),
    });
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
