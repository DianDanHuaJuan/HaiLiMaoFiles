import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../common/app_logger.dart';

/// 组播地址/端口（doc/01 §五 局域网发现）。
const discoveryMulticastAddress = '239.255.255.250';
const discoveryPort = 5245;

/// announce 心跳间隔与离线判定（3×心跳，LocalSend/Syncthing 同族参数收紧版）。
const announceInterval = Duration(seconds: 5);
const offlineTimeout = Duration(seconds: 15);

/// 同一指纹单播回声最短间隔（防风暴）。
const unicastReplyMinInterval = Duration(seconds: 2);

/// announce 载荷（UDP JSON；**只当线索**——身份以 TLS 钉扎 + Bearer 为准）。
class AnnouncePayload {
  const AnnouncePayload({
    required this.version,
    required this.fingerprint,
    required this.name,
    required this.model,
    required this.host,
    required this.port,
    this.wantReply = true,
    this.pend = false,
    this.nas = false,
  });

  final int version;
  final String fingerprint;
  final String name;
  final String model;
  final String host;
  final int port;

  /// true=组播宣告，对端应单播回声；false=回声本身，不再触发回声。
  final bool wantReply;

  /// 粗提示：本机 outbox 仍有 offered（角标真相源仍是 pending 端点）。
  final bool pend;

  /// 本机 NAS 服务是否开启（对端据此落地文件预览页）。
  final bool nas;

  Map<String, Object?> toJson() => {
        'v': version,
        'fp': fingerprint,
        'name': name,
        'model': model,
        'host': host,
        'port': port,
        'r': wantReply ? 1 : 0,
        'pend': pend ? 1 : 0,
        'nas': nas ? 1 : 0,
      };

  /// 解析失败返回 null（乱包/异版本静默丢弃）。
  static AnnouncePayload? decode(String raw) {
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final version = json['v'] as int?;
      if (version != 1) return null;
      return AnnouncePayload(
        version: 1,
        fingerprint: json['fp'] as String,
        name: json['name'] as String,
        model: json['model'] as String,
        host: json['host'] as String,
        port: json['port'] as int,
        wantReply: (json['r'] as int?) != 0,
        pend: (json['pend'] as int?) == 1 || json['pend'] == true,
        nas: (json['nas'] as int?) == 1 || json['nas'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  AnnouncePayload copyWith({
    String? host,
    bool? wantReply,
    bool? pend,
    bool? nas,
  }) =>
      AnnouncePayload(
        version: version,
        fingerprint: fingerprint,
        name: name,
        model: model,
        host: host ?? this.host,
        port: port,
        wantReply: wantReply ?? this.wantReply,
        pend: pend ?? this.pend,
        nas: nas ?? this.nas,
      );
}

abstract class MulticastLock {
  Future<void> acquire();
  Future<void> release();
}

class NoopMulticastLock implements MulticastLock {
  @override
  Future<void> acquire() async {}
  @override
  Future<void> release() async {}
}

/// UDP 组播发现：周期组播 + 收到 wantReply 时立刻单播回声（秒级互见）。
class DiscoveryService {
  DiscoveryService({
    required this.self,
    MulticastLock? multicastLock,
    Future<RawDatagramSocket> Function(
      InternetAddress address,
      int port,
    )? socketFactory,
    this.nowMillis,
  })  : _lock = multicastLock ?? NoopMulticastLock(),
        _socketFactory = socketFactory ?? RawDatagramSocket.bind;

  final AnnouncePayload Function() self;

  final MulticastLock _lock;
  final Future<RawDatagramSocket> Function(InternetAddress, int) _socketFactory;
  final int Function()? nowMillis;

  RawDatagramSocket? _socket;
  Timer? _heartbeat;
  bool _starting = false;

  /// fingerprint → 上次单播回声时刻（毫秒）。
  final Map<String, int> _lastUnicastReplyMs = {};

  final _announceController = StreamController<AnnouncePayload>.broadcast();
  Stream<AnnouncePayload> get announceStream => _announceController.stream;

  bool get isRunning => _socket != null;

  Future<void> start() async {
    if (_socket != null || _starting) return;
    _starting = true;
    try {
      await _lock.acquire();
      final socket = await _socketFactory(
        InternetAddress.anyIPv4,
        discoveryPort,
      ).timeout(const Duration(seconds: 5));
      socket.joinMulticast(
        InternetAddress(discoveryMulticastAddress),
      );
      _socket = socket;

      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        final raw = utf8.decode(datagram.data, allowMalformed: true);
        final payload = AnnouncePayload.decode(raw);
        if (payload == null) return;
        if (payload.fingerprint.isEmpty) return;
        final selfFp = self().fingerprint;
        if (selfFp.isNotEmpty && payload.fingerprint == selfFp) return;

        // 载荷 host 若为空/占位，用报文源 IP（更可靠的拨号线索）
        final sourceHost = datagram.address.address;
        final normalized = _isUsableHost(payload.host)
            ? payload
            : payload.copyWith(host: sourceHost);

        _announceController.add(normalized);

        if (normalized.wantReply) {
          _maybeUnicastReply(to: datagram.address);
        }
      });

      _sendMulticastAnnounce();
      _heartbeat =
          Timer.periodic(announceInterval, (_) => _sendMulticastAnnounce());
      AppLogger.log(
        'Discovery: joined $discoveryMulticastAddress:$discoveryPort '
        '(${announceInterval.inSeconds}s / offline ${offlineTimeout.inSeconds}s)',
        scope: 'discovery',
      );
    } catch (error) {
      AppLogger.log('Discovery start failed: $error', scope: 'discovery');
      await _lock.release();
    } finally {
      _starting = false;
    }
  }

  /// 配对成功等场景主动再推一次组播（缩短互见等待）。
  void announceNow() => _sendMulticastAnnounce();

  Future<void> stop() async {
    _heartbeat?.cancel();
    _heartbeat = null;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        socket.leaveMulticast(InternetAddress(discoveryMulticastAddress));
      } catch (_) {}
      socket.close();
    }
    await _lock.release();
  }

  void _sendMulticastAnnounce() {
    final socket = _socket;
    if (socket == null) return;
    final payload = self();
    if (payload.fingerprint.isEmpty) return;
    final bytes = utf8.encode(jsonEncode(
      payload.copyWith(wantReply: true).toJson(),
    ));
    socket.send(
      bytes,
      InternetAddress(discoveryMulticastAddress),
      discoveryPort,
    );
  }

  /// LocalSend 风格：对组播宣告立刻单播回声（wantReply=false，防环）。
  void _maybeUnicastReply({required InternetAddress to}) {
    final socket = _socket;
    if (socket == null) return;
    final payload = self();
    if (payload.fingerprint.isEmpty) return;

    final now = _now();
    final last = _lastUnicastReplyMs[to.address] ?? 0;
    if (now - last < unicastReplyMinInterval.inMilliseconds) return;
    _lastUnicastReplyMs[to.address] = now;

    final bytes = utf8.encode(jsonEncode(
      payload.copyWith(wantReply: false).toJson(),
    ));
    socket.send(bytes, to, discoveryPort);
  }

  bool _isUsableHost(String host) =>
      host.isNotEmpty && host != '0.0.0.0' && host != '::';

  int _now() =>
      nowMillis?.call() ?? DateTime.now().millisecondsSinceEpoch;

  void dispose() {
    stop();
    _announceController.close();
  }
}
