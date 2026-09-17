import 'package:flutter_test/flutter_test.dart';

import 'package:diubangwenjian/core/discovery/discovery_service.dart';
import 'package:diubangwenjian/core/discovery/peer_registry.dart';
import 'package:diubangwenjian/core/identity/peer.dart';

void main() {
  group('AnnouncePayload 编解码', () {
    test('encode/decode 往返一致', () {
      final payload = AnnouncePayload(
        version: 1,
        fingerprint: 'ab' * 32,
        name: '红米 K60',
        model: 'K60',
        host: '192.168.1.10',
        port: 5244,
      );
      final decoded = AnnouncePayload.decode(
        '{"v":1,"fp":"${'ab' * 32}","name":"红米 K60","model":"K60",'
        '"host":"192.168.1.10","port":5244}',
      );
      expect(decoded, isNotNull);
      expect(decoded!.fingerprint, payload.fingerprint);
      expect(decoded.name, payload.name);
      expect(decoded.host, payload.host);
      expect(decoded.port, payload.port);
    });

    test('异版本/乱包返回 null', () {
      expect(AnnouncePayload.decode('{"v":2,...}'), isNull);
      expect(AnnouncePayload.decode('not json'), isNull);
      expect(
        AnnouncePayload.decode(
          '{"v":1,"fp":"x","name":"n","model":"m","host":"h","port":1}',
        ),
        isNotNull, // 合法最小包
      );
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

    test('90s 超时判离线（sweepExpired）', () {
      registry.onAnnounce(announce('a' * 64));
      expect(registry.onlinePaired, hasLength(1));

      // 89s：未超时
      now += 89000;
      registry.sweepExpired();
      expect(registry.onlinePaired, hasLength(1));

      // +2s（共 91s > 90s）：判离线
      now += 2000;
      registry.sweepExpired();
      expect(registry.onlinePaired, isEmpty);
    });

    test('心跳续命：announce 到达刷新 lastSeen', () {
      registry.onAnnounce(announce('a' * 64));
      for (var i = 0; i < 5; i++) {
        now += 30000; // 30s 心跳
        registry.onAnnounce(announce('a' * 64)); // 续命
        registry.sweepExpired();
        expect(registry.onlinePaired, hasLength(1));
      }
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

      paired.add(peer('c' * 64)); // c 完成配对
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
      expect(events, isNotEmpty);
      expect(events.last, hasLength(1));
      await sub.cancel();
    });
  });
}
