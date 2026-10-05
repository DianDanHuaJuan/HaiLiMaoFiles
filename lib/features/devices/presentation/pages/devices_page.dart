import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../pairing_scan_helper.dart';
import '../peer_landing.dart';
import 'device_pair_page.dart';

/// 设备页：统一列表（本机置顶 + 已配对/新发现），底栏「搜索设备」。
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key});

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  late final Future<DeviceIdentity> _identity =
      serviceLocator.deviceIdentityService.identity;

  List<Peer> _paired = const [];
  List<OnlinePeer> _nearby = const [];
  List<OnlinePeer> _onlinePaired = const [];
  Map<String, int> _pendingByPeer = const {};
  StreamSubscription<List<OnlinePeer>>? _nearbySub;
  StreamSubscription<List<OnlinePeer>>? _onlineSub;
  StreamSubscription? _offerChangesSub;
  bool _listening = false;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    serviceLocator.devicesVisible.addListener(_onVisibility);
    _onVisibility();
  }

  @override
  void dispose() {
    serviceLocator.devicesVisible.removeListener(_onVisibility);
    _stopListening();
    super.dispose();
  }

  void _onVisibility() {
    if (serviceLocator.devicesVisible.value) {
      _startListening();
    } else {
      _stopListening();
      if (_searching && mounted) setState(() => _searching = false);
    }
  }

  void _startListening() {
    if (_listening) return;
    _listening = true;
    _paired = List.unmodifiable(serviceLocator.pairedPeers.value);
    _nearby = List.unmodifiable(serviceLocator.peerRegistry().nearby);
    _onlinePaired =
        List.unmodifiable(serviceLocator.peerRegistry().onlinePaired);
    serviceLocator.pairedPeers.addListener(_onPaired);
    _nearbySub =
        serviceLocator.peerRegistry().nearbyStream.listen(_onNearby);
    _onlineSub = serviceLocator
        .peerRegistry()
        .onlinePairedStream
        .listen(_onOnlinePaired);
    unawaited(_loadTransferHints());
    if (mounted) setState(() {});
  }

  Future<void> _loadTransferHints() async {
    try {
      await serviceLocator.ensureTransferStack();
      final offers = await serviceLocator.offerAcceptService();
      await offers.expireOffers();
      _offerChangesSub ??= offers.changes.listen((_) {
        unawaited(_refreshPendingBadges());
      });
      await _refreshPendingBadges();
    } catch (_) {}
  }

  Future<void> _refreshPendingBadges() async {
    try {
      final store = await serviceLocator.transferTaskStore();
      final inbound = await store.listInboundOffered();
      final map = <String, int>{};
      for (final t in inbound) {
        map[t.peerFingerprint] = (map[t.peerFingerprint] ?? 0) + 1;
      }
      if (!mounted || !_listening) return;
      setState(() => _pendingByPeer = Map.unmodifiable(map));
    } catch (_) {}
  }

  void _stopListening() {
    if (!_listening) return;
    _listening = false;
    serviceLocator.pairedPeers.removeListener(_onPaired);
    unawaited(_nearbySub?.cancel() ?? Future.value());
    unawaited(_onlineSub?.cancel() ?? Future.value());
    unawaited(_offerChangesSub?.cancel() ?? Future.value());
    _nearbySub = null;
    _onlineSub = null;
    _offerChangesSub = null;
  }

  void _onPaired() {
    if (!mounted || !_listening) return;
    setState(() {
      _paired = List.unmodifiable(serviceLocator.pairedPeers.value);
    });
  }

  void _onNearby(List<OnlinePeer> list) {
    if (!mounted || !_listening) return;
    setState(() => _nearby = List.unmodifiable(list));
  }

  void _onOnlinePaired(List<OnlinePeer> list) {
    if (!mounted || !_listening) return;
    setState(() => _onlinePaired = List.unmodifiable(list));
  }

  Future<void> _refreshDevices() async {
    setState(() => _searching = true);
    try {
      final result = await serviceLocator.ensureDiscovery(rebuild: true);
      if (result.ok) {
        serviceLocator.discoveryService().announceNow();
      }
      // 给组播回声一点时间再结束刷新指示
      await Future<void>.delayed(const Duration(milliseconds: 800));
    } catch (_) {
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// 右上角「+」：不经设备卡片，直接扫码接入。
  Future<void> _openQuickScan(BuildContext context) =>
      pairByScanningQr(context);

  @override
  Widget build(BuildContext context) {
    final onlineByFp = {
      for (final o in _onlinePaired) o.fingerprint: o,
    };
    final others = <_DeviceRowData>[
      for (final peer in _paired)
        _DeviceRowData.paired(
          peer: peer,
          online: onlineByFp[peer.fingerprint],
          pendingCount: _pendingByPeer[peer.fingerprint] ?? 0,
        ),
      for (final n in _nearby) _DeviceRowData.discovered(n),
    ];

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          color: const Color(0xFF3D8A5A),
          onRefresh: _refreshDevices,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(14, 20, 14, 112),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '设备',
                          style: Theme.of(context)
                              .textTheme
                              .headlineMedium
                              ?.copyWith(fontSize: 28),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _searching
                              ? '正在刷新附近设备…'
                              : '局域网中的设备 · 下拉刷新',
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: const Color(0xFF8B867C),
                                    fontSize: 13,
                                  ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '扫码添加',
                    onPressed: () => unawaited(_openQuickScan(context)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    icon: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFF1A1918),
                          width: 1.5,
                        ),
                      ),
                      child: const Icon(
                        Icons.add,
                        size: 18,
                        color: Color(0xFF1A1918),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                decoration: _surfaceCard,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    FutureBuilder<DeviceIdentity>(
                      future: _identity,
                      builder: (context, snapshot) {
                        final name = snapshot.data?.deviceName ?? '本机';
                        final model = snapshot.data?.model.trim() ?? '';
                        final brand = snapshot.data?.brand.trim() ?? '';
                        final detail = [
                          if (brand.isNotEmpty) brand,
                          if (model.isNotEmpty) model,
                        ].join(' · ');
                        return _DeviceTile(
                          title: name,
                          subtitle: detail.isEmpty
                              ? '本机'
                              : '本机 · $detail',
                          online: true,
                          onTap: () =>
                              context.go(RoutePaths.devicesSelfFiles),
                          trailing: const Icon(
                            Icons.chevron_right,
                            size: 20,
                            color: Color(0xFFB0ADA6),
                          ),
                        );
                      },
                    ),
                    for (var i = 0; i < others.length; i++) ...[
                      const Divider(
                        height: 1,
                        indent: 52,
                        color: Color(0xFFD7E6D7),
                      ),
                      _RemoteDeviceTile(data: others[i]),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 淡绿底设备卡（对齐旧 NAS 在线卡 F0F9F0）。
BoxDecoration get _surfaceCard => BoxDecoration(
      color: const Color(0xFFF0F9F0),
      borderRadius: BorderRadius.circular(18),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.05),
          blurRadius: 14,
          offset: const Offset(0, 5),
        ),
      ],
    );

class _DeviceRowData {
  const _DeviceRowData._({
    required this.title,
    required this.subtitle,
    required this.kind,
    this.peer,
    this.discovered,
    this.online,
    this.pendingCount = 0,
  });

  factory _DeviceRowData.paired({
    required Peer peer,
    OnlinePeer? online,
    int pendingCount = 0,
  }) {
    final address = online?.address ?? peer.lastSeenAddress ?? '地址未知';
    final bits = <String>[
      '已配对',
      if (peer.model.isNotEmpty) peer.model,
      address,
      if (online == null) '离线',
      if (pendingCount > 0) '待收 $pendingCount',
    ];
    return _DeviceRowData._(
      title: peer.name,
      subtitle: bits.join(' · '),
      kind: _DeviceKind.paired,
      peer: peer,
      online: online,
      pendingCount: pendingCount,
    );
  }

  factory _DeviceRowData.discovered(OnlinePeer device) {
    final bits = <String>[
      '新发现',
      if (device.model.isNotEmpty) device.model,
      device.address,
    ];
    return _DeviceRowData._(
      title: device.name,
      subtitle: bits.join(' · '),
      kind: _DeviceKind.discovered,
      discovered: device,
      online: device,
    );
  }

  final String title;
  final String subtitle;
  final _DeviceKind kind;
  final Peer? peer;
  final OnlinePeer? discovered;
  final OnlinePeer? online;
  final int pendingCount;
}

enum _DeviceKind { paired, discovered }

class _RemoteDeviceTile extends StatelessWidget {
  const _RemoteDeviceTile({required this.data});

  final _DeviceRowData data;

  @override
  Widget build(BuildContext context) {
    final isOnline = data.online != null;
    return _DeviceTile(
      title: data.title,
      subtitle: data.subtitle,
      online: isOnline,
      onTap: () => _onTap(context),
      onLongPress: data.kind == _DeviceKind.paired
          ? () => unawaited(_confirmRevoke(context))
          : null,
      trailing: data.kind == _DeviceKind.discovered
          ? const Icon(Icons.link, size: 18, color: Color(0xFF3D8A5A))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (data.pendingCount > 0)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3D8A5A),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${data.pendingCount}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: Color(0xFFB0ADA6),
                ),
              ],
            ),
    );
  }

  void _onTap(BuildContext context) {
    if (data.kind == _DeviceKind.discovered) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DevicePairPage(device: data.discovered!),
        ),
      );
      return;
    }
    final peer = data.peer!;
    if (data.online == null) {
      unawaited(
        AppDialog.alert(
          context,
          title: '设备不在线',
          message: '对端设备当前不在线，无法进入。请确认对方 APP 在前台且已连上同一 Wi‑Fi。',
        ),
      );
      return;
    }
    unawaited(openPairedPeer(context, peer.fingerprint));
  }

  Future<void> _confirmRevoke(BuildContext context) async {
    final peer = data.peer!;
    final ok = await AppDialog.confirm(
      context,
      title: '解除配对',
      message: '确定忘记「${peer.name}」？双方需各自解除后才能重新配对。',
      okLabel: '解除',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await serviceLocator.revokePeer(peer.fingerprint);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已解除与「${peer.name}」的配对')),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.title,
    required this.subtitle,
    required this.online,
    required this.onTap,
    this.onLongPress,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final bool online;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: online
                    ? const Color(0xFF3D8A5A)
                    : const Color(0xFFD0CDC6),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: online
                          ? const Color(0xFF1A1918)
                          : const Color(0xFF9E9E9E),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: online
                          ? const Color(0xFF8B867C)
                          : const Color(0xFFB0ADA6),
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}
