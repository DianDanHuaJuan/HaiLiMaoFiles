import '../identity/peer.dart';
import 'peer_registry.dart';

/// 单次 ping 结果：true=可达。
typedef PeerPingFn = Future<bool> Function(String fingerprint);

/// 设备页可见时的按需探活（非后台常驻 ping）。
///
/// 策略（避免打爆网络、少探明显离线机）：
/// 1. 已在 announce 在线视图中的跳过（批量探活）；
/// 2. 无 lastSeenAddress 的跳过（无法拨号）；
/// 3. 按配对时间新→旧排序，最多 [maxPeersPerVisit] 台；
/// 4. 并发上限 [maxConcurrent]；
/// 5. 同一指纹短时失败冷却，避免反复切页狂 ping。
class PairedPeerProbe {
  PairedPeerProbe({
    required this.ping,
    required this.peerRegistry,
    this.maxPeersPerVisit = 8,
    this.maxConcurrent = 4,
    this.failureCooldown = const Duration(seconds: 45),
  });

  final PeerPingFn ping;
  final PeerRegistry Function() peerRegistry;

  final int maxPeersPerVisit;
  final int maxConcurrent;
  final Duration failureCooldown;

  final Map<String, int> _failedUntilMs = {};
  final Map<String, int> _failStreak = {};
  bool _running = false;

  static const markOfflineAfterFails = 3;

  /// resume 时清冷却，避免短暂后台后永远探不到。
  void clearFailureCooldown() {
    _failedUntilMs.clear();
    _failStreak.clear();
  }

  /// 配对收尾：对单台强制探活（忽略「已在线」跳过，仍尊重短冷却除非 [force]）。
  Future<bool> probeOne(Peer peer, {bool force = true}) async {
    final address = peer.lastSeenAddress;
    if (address == null || address.isEmpty) return false;

    final registry = peerRegistry();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force) {
      final coolUntil = _failedUntilMs[peer.fingerprint] ?? 0;
      if (now < coolUntil) return registry.isOnline(peer.fingerprint);
    }

    final ok = await ping(peer.fingerprint);
    if (ok) {
      _failedUntilMs.remove(peer.fingerprint);
      _failStreak.remove(peer.fingerprint);
      registry.markReachable(
        fingerprint: peer.fingerprint,
        name: peer.name,
        model: peer.model,
        address: address,
      );
      return true;
    }
    _failedUntilMs[peer.fingerprint] = now + failureCooldown.inMilliseconds;
    final streak = (_failStreak[peer.fingerprint] ?? 0) + 1;
    _failStreak[peer.fingerprint] = streak;
    if (streak >= markOfflineAfterFails) {
      registry.markUnreachable(peer.fingerprint);
    }
    return false;
  }

  /// resume / 前台周期：对所有有地址的已配对强制探活（不跳过当前在线）。
  Future<void> probeAllKnown(List<Peer> paired) async {
    final batch = paired
        .where((p) {
          final address = p.lastSeenAddress;
          return address != null && address.isNotEmpty;
        })
        .toList();
    if (batch.isEmpty) return;
    await _runPool(batch, maxConcurrent, (peer) async {
      await probeOne(peer, force: true);
    });
  }

  /// 由设备 Tab 可见时调用；重入直接忽略。
  Future<void> probeVisible(List<Peer> paired) async {
    if (_running) return;
    _running = true;
    try {
      final registry = peerRegistry();
      final now = DateTime.now().millisecondsSinceEpoch;

      final candidates = paired
          .where((p) {
            if (registry.isOnline(p.fingerprint)) return false;
            final address = p.lastSeenAddress;
            if (address == null || address.isEmpty) return false;
            final coolUntil = _failedUntilMs[p.fingerprint] ?? 0;
            if (now < coolUntil) return false;
            return true;
          })
          .toList()
        ..sort((a, b) => b.pairedAt.compareTo(a.pairedAt));

      final batch = candidates.take(maxPeersPerVisit).toList();
      if (batch.isEmpty) return;

      await _runPool(batch, maxConcurrent, (peer) async {
        await probeOne(peer, force: false);
      });
    } finally {
      _running = false;
    }
  }

  Future<void> _runPool(
    List<Peer> items,
    int concurrency,
    Future<void> Function(Peer peer) work,
  ) async {
    var index = 0;
    Future<void> worker() async {
      while (true) {
        if (index >= items.length) return;
        final i = index++;
        await work(items[i]);
      }
    }

    await Future.wait(
      List.generate(
        concurrency.clamp(1, items.length),
        (_) => worker(),
      ),
    );
  }
}
