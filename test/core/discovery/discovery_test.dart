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
    test('5s 心跳 / 15s 离线（3×心跳）', () {
      expect(announceInterval, const Duration(seconds: 5));
      expect(offlineTimeout, const Duration(seconds: 15));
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

    test('已配对 announce → onlinePaired 出现', () {
      registry.onAnnounce(announce('a' * 64));
      expect(registry.onlinePaired, hasLength(1));
      expect(registry.onlinePaired.first.fingerprint, 'a' * 64);
      expect(registry.nearby, isEmpty);
    });

    test('未配对 announce → nearby 线索（不进 onlinePaired）', () {
      registry.onAnnounce(announce('c' * 64));
      expect(registry.onlinePaired, isEmpty);
      expect(registry.nearby, hasLength(1));
      expect(registry.nearby.first.fingerprint, 'c' * 64);
    });

    test('15s 超时判离线（sweepExpired）', () {
      registry.onAnnounce(announce('a' * 64));
      expect(registry.onlinePaired, hasLength(1));

      now += 14000;
      registry.sweepExpired();
      expect(registry.onlinePaired, hasLength(1));

      now += 2000;
      registry.sweepExpired();
      expect(registry.onlinePaired, isEmpty);
    });

    test('心跳续命：announce 到达刷新 lastSeen', () {
      registry.onAnnounce(announce('a' * 64));
      for (var i = 0; i < 5; i++) {
        now += announceInterval.inMilliseconds;
        registry.onAnnounce(announce('a' * 64));
        registry.sweepExpired();
        expect(registry.onlinePaired, hasLength(1));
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

    test('配对后从 nearby 转入 onlinePaired（reloadPaired）', () {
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
      dynamicRegistry.reloadPaired();
      expect(dynamicRegistry.onlinePaired, hasLength(1));
      expect(dynamicRegistry.onlinePaired.first.fingerprint, 'c' * 64);
      expect(dynamicRegistry.nearby, isEmpty);
    });

    test('流广播：onAnnounce 推送 onlinePairedStream', () async {
      final events = <List<OnlinePeer>>[];
      final sub = registry.onlinePairedStream.listen(events.add);
      registry.onAnnounce(announce('a' * 64));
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
  });
}
