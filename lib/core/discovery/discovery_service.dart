import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../common/app_logger.dart';

/// 组播地址/端口（doc/01 §五 局域网发现）。
const discoveryMulticastAddress = '239.255.255.250';
const discoveryPort = 5245;

/// announce 心跳间隔与离线判定（2×心跳：两拍未见即标灰）。
const announceInterval = Duration(seconds: 5);
const offlineTimeout = Duration(seconds: 10);

/// 在线扫地周期：短于心跳，使 10s 超时不必再等一轮 5s。
const presenceSweepInterval = Duration(seconds: 1);

/// 方案 A：UDP 超时后对已配对短 ping；成功则续 lastSeen，失败再标灰。
const presencePingGateTimeout = Duration(milliseconds: 1200);

/// ping 失败后的冷静期：期内再超时直接标灰，避免每秒重 ping。
const presencePingFailCooldown = Duration(seconds: 40);

/// 同时进行的 presence ping 上限（防局域网风暴）。
const presencePingGateMaxConcurrent = 3;

/// 前台组播 ensure 最多尝试次数（含第一次）。
const discoveryEnsureMaxAttempts = 3;

/// 前台组播失败后的重试间隔（第 2、3 次尝试之前）。
const discoveryEnsureRetryDelays = <Duration>[
  Duration(milliseconds: 500),
  Duration(seconds: 2),
];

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
    this.brand = '',
    this.emoji = '',
    this.wantReply = true,
    this.pend = false,
    this.nas = false,
  });

  final int version;
  final String fingerprint;
  final String name;
  final String brand;
  final String model;

  /// 展示用 emoji（可选；旧包缺省为空）。
  final String emoji;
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
        'brand': brand,
        'model': model,
        if (emoji.isNotEmpty) 'emoji': emoji,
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
        brand: json['brand'] as String? ?? '',
        model: json['model'] as String,
        emoji: json['emoji'] as String? ?? '',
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
        brand: brand,
        model: model,
        emoji: emoji,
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
  bool _announceEnabled = true;
  int _txCount = 0;
  int _rxCount = 0;
  int _lastTxLogMs = 0;
  int _lastRxLogMs = 0;

  /// fingerprint → 上次单播回声时刻（毫秒）。
  final Map<String, int> _lastUnicastReplyMs = {};

  final _announceController = StreamController<AnnouncePayload>.broadcast();
  Stream<AnnouncePayload> get announceStream => _announceController.stream;

  bool get isRunning => _socket != null;

  /// 是否对外宣告（false=隐身：仍收组播，不发 announce/回声）。
  bool get announceEnabled => _announceEnabled;

  void setAnnounceEnabled(bool enabled) {
    if (_announceEnabled == enabled) return;
    _announceEnabled = enabled;
    if (enabled) {
      _sendMulticastAnnounce();
    }
  }

  /// 加入组播。已在跑且 [rebuild] 为 false 时直接成功。
  /// 返回是否已 listen + 心跳就绪。
  Future<bool> start({bool rebuild = false}) async {

    if (rebuild) {
      await stop();
    }
    if (_socket != null) {
      AppLogger.log(
        'discovery start skip: already running',
        scope: 'lan_dbg',
        details: {
          'rebuild': rebuild,
          'tx': _txCount,
          'rx': _rxCount,
        },
      );
      return true;
    }
    if (_starting) {
      AppLogger.log('discovery start skip: in progress', scope: 'lan_dbg');
      return false;
    }
    _starting = true;
    RawDatagramSocket? socket;
    try {
      await _lock.acquire();
      socket = await _socketFactory(
        InternetAddress.anyIPv4,
        discoveryPort,
      ).timeout(const Duration(seconds: 5));
      socket.joinMulticast(
        InternetAddress(discoveryMulticastAddress),
      );
      _socket = socket;
      socket.listen((event) {
        final live = _socket;
        if (live == null || event != RawSocketEvent.read) return;
        final datagram = live.receive();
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

        _rxCount++;
        final now = _now();
        // 首包或 ≥15s 打一条，避免过夜刷屏。
        if (_rxCount == 1 || now - _lastRxLogMs >= 15000) {
          _lastRxLogMs = now;
          AppLogger.log(
            'discovery RX announce',
            scope: 'lan_dbg',
            details: {
              'rx': _rxCount,
              'from': sourceHost,
              'name': normalized.name,
              'fp': _fp8(normalized.fingerprint),
              'peerHost': normalized.host,
              'peerPort': normalized.port,
              'nas': normalized.nas,
              'wantReply': normalized.wantReply,
            },
          );
        }

        _announceController.add(normalized);


        if (normalized.wantReply) {
          _maybeUnicastReply(to: datagram.address);
        }
      });
      _socket = socket;
      socket = null;

      _sendMulticastAnnounce();
      _heartbeat =
          Timer.periodic(announceInterval, (_) => _sendMulticastAnnounce());
      AppLogger.log(
        'Discovery: joined $discoveryMulticastAddress:$discoveryPort '
        '(${announceInterval.inSeconds}s / offline ${offlineTimeout.inSeconds}s)',
        scope: 'discovery',
      );
      final me = self();
      AppLogger.log(
        'discovery JOINED',
        scope: 'lan_dbg',
        details: {
          'group': '$discoveryMulticastAddress:$discoveryPort',
          'selfHost': me.host,
          'selfPort': me.port,
          'selfFp': _fp8(me.fingerprint),
          'selfNas': me.nas,
          'announceEnabled': _announceEnabled,
        },
      );

      socket = null;
      return true;
    } catch (error) {
      AppLogger.log('Discovery start failed: $error', scope: 'discovery');
      AppLogger.log(
        'discovery JOIN FAILED',
        scope: 'lan_dbg',
        error: error,
      );

      final leftover = _socket ?? socket;
      _socket = null;
      if (leftover != null) {
        try {
          leftover.close();
        } catch (_) {}
      }
      await _lock.release();
      return false;
    } finally {
      _starting = false;
    }
  }

  /// 配对成功等场景主动再推一次组播（缩短互见等待）。
  void announceNow() => _sendMulticastAnnounce();

  Future<void> stop() async {
    AppLogger.log(
      'discovery STOP',
      scope: 'lan_dbg',
      details: {'hadSocket': _socket != null, 'tx': _txCount, 'rx': _rxCount},
    );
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
    if (!_announceEnabled) {
      AppLogger.log('discovery TX skipped: announce disabled', scope: 'lan_dbg');
      return;
    }
    final socket = _socket;
    if (socket == null) {
      AppLogger.log('discovery TX skipped: no socket', scope: 'lan_dbg');
      return;
    }
    final payload = self();
    if (payload.fingerprint.isEmpty) {
      AppLogger.log('discovery TX skipped: empty fp', scope: 'lan_dbg');
      return;
    }
    final bytes = utf8.encode(jsonEncode(
      payload.copyWith(wantReply: true).toJson(),
    ));
    socket.send(
      bytes,
      InternetAddress(discoveryMulticastAddress),
      discoveryPort,
    );
    _txCount++;
    final now = _now();
    if (_txCount == 1 || now - _lastTxLogMs >= 15000) {
      _lastTxLogMs = now;
      AppLogger.log(
        'discovery TX announce',
        scope: 'lan_dbg',
        details: {
          'tx': _txCount,
          'host': payload.host,
          'port': payload.port,
          'fp': _fp8(payload.fingerprint),
          'nas': payload.nas,
          'name': payload.name,
        },
      );
    }
  }

  static String _fp8(String fp) =>
      fp.length >= 8 ? fp.substring(0, 8) : fp;

  /// LocalSend 风格：对组播宣告立刻单播回声（wantReply=false，防环）。
  void _maybeUnicastReply({required InternetAddress to}) {
    if (!_announceEnabled) return;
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
