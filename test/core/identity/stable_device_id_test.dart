import 'package:flutter_test/flutter_test.dart';

import 'package:diubangwenjian/core/identity/stable_device_id.dart';
import 'package:diubangwenjian/core/pairing/pairing_payload.dart';
import 'package:diubangwenjian/core/pairing/pairing_services.dart';

void main() {
  group('StableDeviceIdService.hashStableId', () {
    test('同输入确定性；不同输入不同哈希', () {
      final a = StableDeviceIdService.hashStableId('android-id-1');
      final b = StableDeviceIdService.hashStableId('android-id-1');
      final c = StableDeviceIdService.hashStableId('android-id-2');
      expect(a, b);
      expect(a, isNot(c));
      expect(a, hasLength(64));
    });
  });

  group('EnrollRequest/Response sid 字段', () {
    test('toJson/fromJson 往返保留 sid', () {
      final req = EnrollRequest(
        ticket: 't',
        fingerprint: 'aa' * 32,
        deviceName: 'A',
        model: 'M',
        listenPort: 5244,
        stableIdHash: 'sid-abc',
      );
      final round = EnrollRequest.fromJson(req.toJson());
      expect(round.stableIdHash, 'sid-abc');

      final resp = EnrollResponse(
        fingerprint: 'bb' * 32,
        deviceName: 'B',
        model: 'N',
        secret: '11' * 32,
        stableIdHash: 'sid-xyz',
      );
      expect(EnrollResponse.fromJson(resp.toJson()).stableIdHash, 'sid-xyz');
    });

    test('缺省 sid 兼容旧载荷', () {
      final req = EnrollRequest.fromJson({
        'ticket': '',
        'fp': 'aa' * 32,
        'name': 'A',
        'model': 'M',
        'listenPort': 5244,
      });
      expect(req.stableIdHash, isNull);
    });
  });

  group('PairingPayload sid', () {
    test('encode/decode 含 sid', () {
      final payload = PairingPayload(
        version: 4,
        host: '1.2.3.4',
        port: 5244,
        deviceName: 'N',
        model: 'M',
        fingerprint: 'ab' * 32,
        ticket: 't',
        serverPublicKey: 'dGVzdA',
        stableIdHash: 'sid-qr',
      );
      final decoded = PairingPayload.decode(payload.encode());
      expect(decoded!.stableIdHash, 'sid-qr');
    });
  });
}
