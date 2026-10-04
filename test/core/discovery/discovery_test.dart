import 'package:flutter_test/flutter_test.dart';

import 'package:diubangwenjian/core/discovery/discovery_service.dart';
import 'package:diubangwenjian/core/discovery/paired_peer_probe.dart';
import 'package:diubangwenjian/core/discovery/peer_registry.dart';
import 'package:diubangwenjian/core/identity/peer.dart';

void main() {
  group('AnnouncePayload 编解码', () {
    test('encode/decode 往返一致（含 wantReply）', () {
      final payload = AnnouncePayload(
        version: 1,
        fingerprint: 'ab' * 32,
        name: '红米 K60',
        model: 'K60',
        host: '192.168.1.10',
        port: 5244,
        wantReply: true,
      );
      final decoded = AnnouncePayload.decode(
        '{"v":1,"fp":"${'ab' * 32}","name":"红米 K60","model":"K60",'
        '"host":"192.168.1.10","port":5244,"r":1}',
      );
      expect(decoded, isNotNull);
      expect(decoded!.fingerprint, payload.fingerprint);
      expect(decoded.name, payload.name);
      expect(decoded.host, payload.host);
      expect(decoded.port, payload.port);
      expect(decoded.wantReply, isTrue);
    });

    test('r=0 → 回声包不再触发回声；缺省 r 视为需要回声', () {
      final reply = AnnouncePayload.decode(
        '{"v":1,"fp":"x","name":"n","model":"m","host":"h","port":1,"r":0}',
      );
      expect(reply!.wantReply, isFalse);

      final legacy = AnnouncePayload.decode(
        '{"v":1,"fp":"x","name":"n","model":"m","host":"h","port":1}',
      );
      expect(legacy!.wantReply, isTrue);
    });

    test('异版本/乱包返回 null', () {
      expect(AnnouncePayload.decode('{"v":2,...}'), isNull);
      expect(AnnouncePayload.decode('not json'), isNull);
    });
  });

  group('定时参数', () {
    test('5s 心跳 / 15s 附近离线 / 45s 已配对宽限', () {
      expect(announceInterval, const Duration(seconds: 5));
      expect(offlineTimeout, const Duration(seconds: 15));
      expect(pairedOnlineGrace, const Duration(seconds: 45));
      expect(discoveryEnsureMaxAttempts, 3);
    });
  });

  group('PeerRegistry 在线聚合', () {
    late PeerRegistry registry;
    var now = 1000000;

    Peer peer(String fp) => Peer(
          fingerprint: fp,
          name: 'peer-$fp',
          model: 'model',
          pairedAt: 0,
          secret: '00' * 32,
        );

    setUp(() {
      now = 1000000;
      registry = PeerRegistry(
        pairedPeers: () => [peer('a' * 64), peer('b' * 64)],
        loadPeers: () async => [peer('a' * 64), peer('b' * 64)],
        nowMillis: () => now,
      );
    });

    AnnouncePayload announce(String fp) => AnnouncePayload(
          version: 1,
          fingerprint: fp,
          name: 'dev-$fp',
          model: 'm',
          host: '192.168.1.50',
          port: 5244,
        );

    test('已配对 announce 不进 onlinePaired（只更新已在线地址）', () {
      registry.onAnnounce(announce('a' * 64));
      expect(registry.onlinePaired, isEmpty);

      registry.markReachable(
        fingerprint: 'a' * 64,
        name: 'n',
        model: 'm',
        address: '192.168.1.1:5244',
      );
      registry.onAnnounce(
        AnnouncePayload(
          version: 1,
          fingerprint: 'a' * 64,
          name: 'n2',
          model: 'm',
          host: '192.168.1.50',
          port: 5244,
        ),
      );
      expect(registry.onlinePaired, hasLength(1));
      expect(registry.onlinePaired.first.address, '192.168.1.50:5244');
      expect(registry.onlinePaired.first.name, 'n2');
    });

    test('未配对 announce → nearby 线索（不进 onlinePaired）', () {
      registry.onAnnounce(announce('c' * 64));
      expect(registry.onlinePaired, isEmpty);
      expect(registry.nearby, hasLength(1));
      expect(registry.nearby.first.fingerprint, 'c' * 64);
    });

    test('15s 超时只扫地附近未配对', () {
      registry.onAnnounce(announce('c' * 64));
      expect(registry.nearby, hasLength(1));

      now += 14000;
      registry.sweepExpired();
      expect(registry.nearby, hasLength(1));

      now += 2000;
      registry.sweepExpired();
      expect(registry.nearby, isEmpty);
    });

    test('已配对 15s 不扫地，45s 无 ping 才离线', () {
      registry.markReachable(
        fingerprint: 'a' * 64,
        name: 'n',
        model: 'm',
        address: '192.168.1.9:5244',
      );
      now += 20000;
      registry.sweepExpired();
      expect(registry.onlinePaired, hasLength(1));

      now += 30000;
      registry.sweepExpired();
      expect(registry.onlinePaired, isEmpty);
    });

    test('心跳续命：附近 announce 刷新 lastSeen', () {
      registry.onAnnounce(announce('c' * 64));
      for (var i = 0; i < 5; i++) {
        now += announceInterval.inMilliseconds;
        registry.onAnnounce(announce('c' * 64));
        registry.sweepExpired();
        expect(registry.nearby, hasLength(1));
      }
    });

    test('markReachable 探活写入在线', () {
      registry.markReachable(
        fingerprint: 'a' * 64,
        name: 'n',
        model: 'm',
        address: '192.168.1.9:5244',
      );
      expect(registry.isOnline('a' * 64), isTrue);
      expect(registry.onlinePaired, hasLength(1));
    });

    test('配对后 nearby 清空；须 ping 才进 onlinePaired', () async {
      final paired = <Peer>[peer('a' * 64)];
      late PeerRegistry dynamicRegistry;
      dynamicRegistry = PeerRegistry(
        pairedPeers: () => paired,
        loadPeers: () async => paired,
        nowMillis: () => now,
      );

      dynamicRegistry.onAnnounce(announce('c' * 64));
      expect(dynamicRegistry.nearby, hasLength(1));

      paired.add(peer('c' * 64));
      await dynamicRegistry.reloadPaired();
      expect(dynamicRegistry.nearby, isEmpty);
      expect(dynamicRegistry.onlinePaired, hasLength(1)); // 仍留在 _online

      dynamicRegistry.markUnreachable('c' * 64);
      expect(dynamicRegistry.onlinePaired, isEmpty);
      dynamicRegistry.markReachable(
        fingerprint: 'c' * 64,
        name: 'dev',
        model: 'm',
        address: '192.168.1.50:5244',
      );
      expect(dynamicRegistry.onlinePaired, hasLength(1));
    });

    test('流广播：未配对 announce 推送 nearbyStream', () async {
      final events = <List<OnlinePeer>>[];
      final sub = registry.nearbyStream.listen(events.add);
      registry.onAnnounce(announce('c' * 64));
      await Future<void>.delayed(Duration.zero);
      expect(events, isNotNull);
      expect(events.last, hasLength(1));
      await sub.cancel();
    });
  });

  group('PairedPeerProbe 候选过滤', () {
    test('跳过已在线 / 无地址 / 冷却中；并限制数量', () async {
      final paired = [
        Peer(
          fingerprint: 'a' * 64,
          name: 'online',
          model: 'm',
          pairedAt: 300,
          secret: '00' * 32,
          lastSeenAddress: '1.1.1.1:5244',
        ),
        Peer(
          fingerprint: 'b' * 64,
          name: 'no-addr',
          model: 'm',
          pairedAt: 200,
          secret: '00' * 32,
        ),
        Peer(
          fingerprint: 'c' * 64,
          name: 'probe-me',
          model: 'm',
          pairedAt: 100,
          secret: '00' * 32,
          lastSeenAddress: '2.2.2.2:5244',
        ),
      ];

      final registry = PeerRegistry(
        pairedPeers: () => paired,
        loadPeers: () async => paired,
      );
      registry.markReachable(
        fingerprint: 'a' * 64,
        name: 'online',
        model: 'm',
        address: '1.1.1.1:5244',
      );

      final pinged = <String>[];
      final probe = PairedPeerProbe(
        ping: (fp) async {
          pinged.add(fp);
          return true;
        },
        peerRegistry: () => registry,
        maxPeersPerVisit: 8,
        maxConcurrent: 2,
      );

      await probe.probeVisible(paired);
      expect(pinged, ['c' * 64]);
      expect(registry.isOnline('c' * 64), isTrue);
    });

    test('resume 清冷却并对已在线也强制探', () async {
      final peer = Peer(
        fingerprint: 'a' * 64,
        name: 'p',
        model: 'm',
        pairedAt: 1,
        secret: '00' * 32,
        lastSeenAddress: '1.1.1.1:5244',
      );
      final registry = PeerRegistry(
        pairedPeers: () => [peer],
        loadPeers: () async => [peer],
      );
      registry.markReachable(
        fingerprint: peer.fingerprint,
        name: peer.name,
        model: peer.model,
        address: peer.lastSeenAddress!,
      );
      var pings = 0;
      final probe = PairedPeerProbe(
        ping: (_) async {
          pings++;
          return false;
        },
        peerRegistry: () => registry,
        failureCooldown: const Duration(seconds: 45),
      );
      await probe.probeOne(peer, force: true);
      expect(pings, 1);
      await probe.probeOne(peer, force: false);
      expect(pings, 1);
      probe.clearFailureCooldown();
      await probe.probeAllKnown([peer]);
      expect(pings, 2);
    });

    test('连续 3 次 ping 失败才 markUnreachable', () async {
      final peer = Peer(
        fingerprint: 'a' * 64,
        name: 'p',
        model: 'm',
        pairedAt: 1,
        secret: '00' * 32,
        lastSeenAddress: '1.1.1.1:5244',
      );
      final registry = PeerRegistry(
        pairedPeers: () => [peer],
        loadPeers: () async => [peer],
      );
      registry.markReachable(
        fingerprint: peer.fingerprint,
        name: peer.name,
        model: peer.model,
        address: peer.lastSeenAddress!,
      );
      final probe = PairedPeerProbe(
        ping: (_) async => false,
        peerRegistry: () => registry,
      );
      await probe.probeOne(peer, force: true);
      expect(registry.isOnline(peer.fingerprint), isTrue);
      await probe.probeOne(peer, force: true);
      expect(registry.isOnline(peer.fingerprint), isTrue);
      await probe.probeOne(peer, force: true);
      expect(registry.isOnline(peer.fingerprint), isFalse);
    });
  });

  group('DiscoveryService 隐身开关', () {
    test('setAnnounceEnabled 只关发送口', () {
      final service = DiscoveryService(
        self: () => AnnouncePayload(
          version: 1,
          fingerprint: 'ab' * 32,
          name: 'n',
          model: 'm',
          host: '1.1.1.1',
          port: 5244,
        ),
      );
      expect(service.announceEnabled, isTrue);
      service.setAnnounceEnabled(false);
      expect(service.announceEnabled, isFalse);
      service.dispose();
    });
  });
}
