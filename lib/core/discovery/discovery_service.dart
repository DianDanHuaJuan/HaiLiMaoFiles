import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../common/app_logger.dart';

/// 组播地址/端口（doc/01 §五 局域网发现；与旧仓库同风格）。
const discoveryMulticastAddress = '239.255.255.250';
const discoveryPort = 5245;

/// announce 心跳间隔（30s）与离线判定超时（90s = 3 个周期，风险预案定案）。
const announceInterval = Duration(seconds: 30);
const offlineTimeout = Duration(seconds: 90);

/// announce 载荷（UDP 组播 JSON；**只当线索**——身份以 TLS 指纹 +
/// HMAC 为准，决策：安全不变式）。
///
/// 字段与 PairingPayload 对齐但更轻：不带 ticket/port 冗余字段，
/// port 单独携带（宿主端口可改）。
class AnnouncePayload {
  const AnnouncePayload({
    required this.version,
    required this.fingerprint,
    required this.name,
    required this.model,
    required this.host,
    required this.port,
  });

  /// 协议版本（v1：阶段 2 最小集）。
  final int version;
  final String fingerprint;
  final String name;
  final String model;
  final String host;
  final int port;

  Map<String, Object?> toJson() => {
        'v': version,
        'fp': fingerprint,
        'name': name,
        'model': model,
        'host': host,
        'port': port,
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
      );
    } catch (_) {
      return null;
    }
  }
}

/// UDP 组播发现（doc/02 core/discovery：discovery_service）。
///
/// 双向：周期组播自机 announce（携带指纹/名称/地址/宿主端口）+
/// 监听组播流（远端 announce → [onAnnounce] 回调）。
/// 在线状态聚合（90s 超时）由 PeerRegistry 负责，本类只收发。
///
/// [MulticastLock]：Android 不持锁组播包被路由层丢弃（ROM 常见坑）；
/// 测试注入假实现；真机由平台桥持有。
abstract class MulticastLock {
  Future<void> acquire();
  Future<void> release();
}

/// 平台桥空实现（非 Android 平台/测试：无需锁）。
class NoopMulticastLock implements MulticastLock {
  @override
  Future<void> acquire() async {}
  @override
  Future<void> release() async {}
}

/// 发现服务。构造后 [start]：入组播组 → 起监听 → 周期心跳。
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

  /// 自机 announce 内容（宿主地址/端口变化时由宿主侧重启发现）。
  final AnnouncePayload Function() self;

  final MulticastLock _lock;
  final Future<RawDatagramSocket> Function(InternetAddress, int) _socketFactory;
  final int Function()? nowMillis;

  RawDatagramSocket? _socket;
  Timer? _heartbeat;
  bool _starting = false;

  /// 远端 announce 流（PeerRegistry 消费）。
  final _announceController = StreamController<AnnouncePayload>.broadcast();
  Stream<AnnouncePayload> get announceStream => _announceController.stream;

  bool get isRunning => _socket != null;

  /// 启动（幂等；bootstrap 调用）。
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
        // 自机回环 announce 丢弃（同机测试/多网卡回显）
        final selfFp = self().fingerprint;
        if (selfFp.isNotEmpty && payload.fingerprint == selfFp) return;
        _announceController.add(payload);
      });

      _sendAnnounce();
      _heartbeat = Timer.periodic(announceInterval, (_) => _sendAnnounce());
      AppLogger.log(
        'Discovery: joined $discoveryMulticastAddress:$discoveryPort',
        scope: 'discovery',
      );
    } catch (error) {
      AppLogger.log('Discovery start failed: $error', scope: 'discovery');
      await _lock.release();
    } finally {
      _starting = false;
    }
  }

  /// 停止（离组 + 停心跳；宿主端口变更时重启用）。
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

  void _sendAnnounce() {
    final socket = _socket;
    if (socket == null) return;
    final payload = self();
    if (payload.fingerprint.isEmpty) return;
    final bytes = utf8.encode(jsonEncode(payload.toJson()));
    socket.send(
      bytes,
      InternetAddress(discoveryMulticastAddress),
      discoveryPort,
    );
  }

  void dispose() {
    stop();
    _announceController.close();
  }
}
