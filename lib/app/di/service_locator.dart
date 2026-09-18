import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/auth/peer_fingerprint_middleware.dart';
import '../../core/common/app_logger.dart';
import '../../core/common/key_value_store.dart';
import '../../core/database/app_database.dart';
import '../../core/discovery/discovery_service.dart';
import '../../core/discovery/paired_peer_probe.dart';
import '../../core/discovery/peer_registry.dart';
import '../../core/discovery/platform_multicast_lock.dart';
import '../../core/host/http_host_service.dart';
import '../../core/identity/device_identity_service.dart';
import '../../core/identity/identity_key_store.dart';
import '../../core/identity/migrations.dart' as identity;
import '../../core/identity/peer.dart';
import '../../core/identity/peer_repository.dart';
import '../../core/identity/tls_certificate_manager.dart';
import '../../core/network/peer_address.dart';
import '../../core/network/peer_api_client.dart';
import '../../core/pairing/pairing_services.dart';
import '../../features/devices/data/host_endpoints/pairing_endpoint.dart';
import '../../features/devices/data/host_endpoints/ping_endpoint.dart';

/// Central dependency registry (core services register first).
/// 阶段 1：数据库 + TLS 身份 + peer 表 + 配对（扫码/密码）+ 最小宿主。
Future<void> configureDependencies({
  required KeyValueStore keyValueStore,
}) async {
  await ServiceLocator().init(
    keyValueStore: keyValueStore,
    hostPort: defaultHostPort,
  );
}

/// 宿主默认端口（doc/04 §3.2：端口可在概览下拉改）。
const defaultHostPort = 5244;

class ServiceLocator {
  static final ServiceLocator _instance = ServiceLocator._internal();
  factory ServiceLocator() => _instance;
  ServiceLocator._internal();

  KeyValueStore? _keyValueStore;
  DeviceIdentityService? _deviceIdentityService;

  // 懒初始化缓存 Future 而非结果：bootstrap 的 fire-and-forget 宿主链路
  // 与 UI 触发的同服务并发调用共享同一 Future——否则竞态下会构造两个
  // AppDatabase，MigrationRegistry 二次注册同版本迁移即崩。
  Future<Database>? _sqliteFuture;
  Future<PeerRepository>? _peerRepositoryFuture;
  Future<PairingHostService>? _pairingHostServiceFuture;
  Future<PairingClientService>? _pairingClientServiceFuture;
  Future<HttpHostService>? _hostServiceFuture;
  HttpHostService? _hostService;
  DiscoveryService? _discoveryService;
  PeerRegistry? _peerRegistry;
  PeerApiClient? _peerApiClient;
  PeerApiClient? _probeApiClient;
  PairedPeerProbe? _pairedPeerProbe;
  Timer? _sweepTimer;
  StreamSubscription<AnnouncePayload>? _announceSubscription;

  int _hostPort = defaultHostPort;
  String? _hostAddress;
  Future<String>? _addressFuture;

  Future<void> init({
    required KeyValueStore keyValueStore,
    required int hostPort,
  }) async {
    _keyValueStore = keyValueStore;
    _hostPort = hostPort;
    // 地址探测为真实网络 IO——不阻塞 DI 装配（测试 fake-async 环境
    // await 真实 IO 会挂死；宿主链路按需 resolvedAddress 等待）
    _addressFuture ??= _detectLocalAddress();
  }

  /// 已配对设备全局通知（概览/设备两页共用；阶段 2 被 PeerRegistry
  /// 在线流正式替代——阶段 1 最小可见性方案）。
  ///
  /// 配对成功 / 吊销后调 [refreshPairedPeers] 推送最新 peer 列表，
  /// 页面用 ValueListenableBuilder 监听。
  final ValueNotifier<List<Peer>> pairedPeers = ValueNotifier([]);

  /// 重读 peer 表并广播（静默失败保空表——DB 不可用时 UI 退化为空态）。
  Future<void> refreshPairedPeers() async {
    try {
      final repository = await peerRepository();
      pairedPeers.value = await repository.getAll();
    } catch (_) {}
  }

  KeyValueStore get keyValueStore => _keyValueStore!;

  int get hostPort => _hostPort;

  /// 同步缓存地址（探测未完成时为回退值；概览展示按需用 [resolvedAddress]）。
  String get hostAddress => _hostAddress ?? '0.0.0.0';

  /// 探测完成后的地址（宿主/二维码等需要准确地址的链路 await 此值）。
  Future<String> get resolvedAddress async {
    final future = _addressFuture;
    if (future != null) {
      _hostAddress = await future;
    }
    return _hostAddress ?? '0.0.0.0';
  }

  /// 单库（app.db）：按需初始化，迁移含 identity 注册的 v1。
  Future<Database> sqlite() {
    return _sqliteFuture ??= () async {
      final appDb = AppDatabase(migrations: [
        ...identity.identityMigrations,
      ]);
      return appDb.database;
    }();
  }

  /// peer 表仓库（信任模型核心）。
  Future<PeerRepository> peerRepository() {
    return _peerRepositoryFuture ??= () async {
      final sqlite = await this.sqlite();
      return PeerRepository(db: () => sqlite);
    }();
  }

  /// 设备身份（含 TLS 指纹=Device ID）。首次访问触发证书加载/生成。
  DeviceIdentityService get deviceIdentityService {
    _deviceIdentityService ??= DeviceIdentityService(
      certificateManager: TlsCertificateManager(
        keyStore: const IdentityKeyStore(),
      ),
      keyValueStore: keyValueStore, // 批次 E：改名持久化
    );
    return _deviceIdentityService!;
  }

  /// 被配对侧服务（生成二维码/密码 + enroll 处理）。
  Future<PairingHostService> pairingHostService() {
    return _pairingHostServiceFuture ??= () async {
      final identityService = deviceIdentityService;
      return PairingHostService(
        peerRepository: await peerRepository(),
        keyValueStore: keyValueStore,
        identity: () async {
          final i = await identityService.identity;
          return (
            fingerprint: i.fingerprint,
            name: i.deviceName,
            model: i.model,
          );
        },
        localAddress: await resolvedAddress,
        port: hostPort,
        onPeerWritten: (peer) => onPairingSettled(peer),
      );
    }();
  }

  /// 发起侧服务（扫码/密码 enroll 上报）。
  Future<PairingClientService> pairingClientService() {
    return _pairingClientServiceFuture ??= () async {
      return PairingClientService(
        peerRepository: await peerRepository(),
      );
    }();
  }

  /// 确保常驻宿主已监听（配对前调用，避免尚未 bind 就 enroll）。
  Future<void> ensureHostRunning() async {
    if (_keyValueStore == null) return; // DI 未就绪（单测）时跳过
    AppLogger.log(
      'ensureHostRunning…',
      scope: 'pairing',
      details: {'alreadyRunning': isHostRunning, 'port': hostPort},
    );
    final host = await hostService();
    if (!host.isRunning) {
      await host.start();
    }
    AppLogger.log(
      'ensureHostRunning done',
      scope: 'pairing',
      details: {
        'running': host.isRunning,
        'boundPort': host.boundPort,
      },
    );
  }

  bool get isHostRunning => _hostService?.isRunning ?? false;

  int? get boundHostPort => _hostService?.boundPort;

  /// 常驻宿主（bindSecure + 配对端点；阶段 2 增挂互传端点）。
  Future<HttpHostService> hostService() {
    return _hostServiceFuture ??= () async {
      final router = Router();
      final pairing = await pairingHostService();
      router.post(
        PairingEndpoint.path,
        PairingEndpoint(hostService: pairing).handler,
      );
      router.post(
        PairPasswordEndpoint.path,
        PairPasswordEndpoint(hostService: pairing).handler,
      );
      router.get(
        PingEndpoint.path,
        PingEndpoint(identityService: deviceIdentityService).handler,
      );
      final host = HttpHostService(
        port: hostPort,
        securityContext: deviceIdentityService.serverSecurityContext(),
        publicRoutes: router,
        // 局域网轻量认证（指纹头 + Bearer）：配对端点为认证前引导，豁免
        middlewares: [
          peerFingerprintMiddleware(
            peerLookup: (fingerprint) async =>
                (await peerRepository()).findByFingerprint(fingerprint),
            exemptPaths: {
              PairingEndpoint.path,
              PairPasswordEndpoint.path,
            },
          ),
        ],
      );
      _hostService = host;
      return host;
    }();
  }

  /// 发现服务（UDP 组播 announce；依赖身份/地址，懒启动）。
  DiscoveryService discoveryService() {
    return _discoveryService ??= DiscoveryService(
      multicastLock: PlatformMulticastLock(),
      self: () {
        // 同步快照：身份缓存未就绪时指纹字段为空——心跳周期内自愈
        final identity = deviceIdentityService.cachedIdentity;
        return AnnouncePayload(
          version: 1,
          fingerprint: identity?.fingerprint ?? '',
          name: identity?.deviceName ?? '未知设备',
          model: identity?.model ?? 'unknown',
          host: _hostAddress ?? '0.0.0.0',
          port: _hostPort,
        );
      },
    );
  }

  /// 在线状态聚合（announce ∩ peers 表；设备页/interact 页消费）。
  PeerRegistry peerRegistry() {
    return _peerRegistry ??= PeerRegistry(
      pairedPeers: () => pairedPeers.value,
      loadPeers: () async {
        await refreshPairedPeers();
        return pairedPeers.value;
      },
    );
  }

  /// 受信 API 客户端（连接测试/阶段 2 互传）。
  /// 每次取用时刷新本机指纹（身份异步就绪后避免空串）。
  PeerApiClient peerApiClient() {
    final fp = deviceIdentityService.cachedIdentity?.fingerprint ?? '';
    final cached = _peerApiClient;
    if (cached == null || cached.selfFingerprint != fp) {
      _peerApiClient = PeerApiClient(
        peerRepository: peerRepository,
        selfFingerprint: fp,
      );
    }
    return _peerApiClient!;
  }

  /// 设备页按需探活（短超时，避免离线机拖死整批）。
  PeerApiClient _probePeerApiClient() {
    final fp = deviceIdentityService.cachedIdentity?.fingerprint ?? '';
    final cached = _probeApiClient;
    if (cached == null || cached.selfFingerprint != fp) {
      _probeApiClient = PeerApiClient(
        peerRepository: peerRepository,
        selfFingerprint: fp,
        connectTimeout: const Duration(seconds: 1),
        receiveTimeout: const Duration(seconds: 1),
      );
    }
    return _probeApiClient!;
  }

  /// 切到设备 Tab 时触发的按需 ping（非后台常驻）。
  PairedPeerProbe pairedPeerProbe() {
    return _pairedPeerProbe ??= PairedPeerProbe(
      ping: (fingerprint) async {
        final response =
            await _probePeerApiClient().get(fingerprint, '/api/v1/ping');
        return response != null;
      },
      peerRegistry: peerRegistry,
    );
  }

  /// 配对成功收尾（双边对称）：刷新列表、暂态在线、组播、单点探活。
  Future<void> onPairingSettled(Peer peer) async {
    await refreshPairedPeers();
    await peerRegistry().reloadPaired();
    discoveryService().announceNow();

    final address = peer.lastSeenAddress;
    if (address != null && address.isNotEmpty) {
      peerRegistry().markReachable(
        fingerprint: peer.fingerprint,
        name: peer.name,
        model: peer.model,
        address: address,
      );
      unawaited(pairedPeerProbe().probeOne(peer, force: true));
    }
    peerApiClient().invalidate(peer.fingerprint);
    _probeApiClient?.invalidate(peer.fingerprint);
  }

  /// 设备 Tab 可见：对 peers 表做节流探活。
  Future<void> probePairedPeersOnDevicesVisible() async {
    await pairedPeerProbe().probeVisible(pairedPeers.value);
  }

  /// 启动发现链路（bootstrap 调用；宿主启动后）：
  /// 组播 announce + 监听 + 在线聚合 + 周期超时扫描 + 已配对地址回写。
  Future<void> startDiscovery() async {
    // 身份/地址就绪再广播（announce 带真实指纹）
    await deviceIdentityService.identity;
    await resolvedAddress;

    final registry = peerRegistry();
    final discovery = discoveryService();

    _announceSubscription?.cancel();
    _announceSubscription = discovery.announceStream.listen((payload) {
      registry.onAnnounce(payload);
      unawaited(_syncPairedAddress(payload));
    });

    _sweepTimer?.cancel();
    _sweepTimer = Timer.periodic(announceInterval, (_) {
      registry.sweepExpired();
    });

    await discovery.start();
  }

  /// 已配对设备 announce 到达时回写 lastSeenAddress（ping/互传拨号用）。
  Future<void> _syncPairedAddress(AnnouncePayload payload) async {
    try {
      final repo = await peerRepository();
      final existing = await repo.findByFingerprint(payload.fingerprint);
      if (existing == null) return;
      final address = PeerAddress.format(payload.host, payload.port);
      if (address == null) return;
      if (existing.lastSeenAddress == address) return;
      await repo.updateLastSeenAddress(payload.fingerprint, address);
      await refreshPairedPeers();
      peerApiClient().invalidate(payload.fingerprint);
      _probeApiClient?.invalidate(payload.fingerprint);
    } catch (_) {}
  }

  /// 停止发现（测试/宿主重建用）。
  Future<void> stopDiscovery() async {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    await _announceSubscription?.cancel();
    _announceSubscription = null;
    await _discoveryService?.stop();
  }

  /// 本机局域网地址（配对二维码/概览展示用；取首个非回环 IPv4）。
  Future<String> _detectLocalAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (!address.isLoopback) return address.address;
        }
      }
    } catch (_) {}
    return '0.0.0.0';
  }
}

final serviceLocator = ServiceLocator();
