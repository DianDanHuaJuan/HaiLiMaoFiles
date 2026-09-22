import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/pairing/pairing_payload.dart';
import '../../../../core/storage/local_system_stats.dart';

/// 概览 · 方案 A：身份头 + 胶囊操作 + 弱化指标 / 白底已连接列表。
class OverviewPage extends StatefulWidget {
  const OverviewPage({super.key});

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  late Future<DeviceIdentity> _identityFuture;
  late Future<String> _pairingPasswordFuture;
  late Future<LocalSystemStats> _statsFuture;

  @override
  void initState() {
    super.initState();
    _reloadFutures();
  }

  void _reloadFutures() {
    _identityFuture = serviceLocator.deviceIdentityService.identity;
    _pairingPasswordFuture =
        serviceLocator.pairingHostService().then((h) => h.pairingPassword());
    _statsFuture = LocalSystemStatsSource().read();
  }

  Future<void> _refresh() async {
    setState(_reloadFutures);
    await Future.wait([
      _identityFuture,
      _pairingPasswordFuture,
      _statsFuture,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 112),
            children: [
              Text(
                '设备信息',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontSize: 28,
                    ),
              ),
              const SizedBox(height: 16),
              _LocalHeroCard(
                identityFuture: _identityFuture,
                pairingPasswordFuture: _pairingPasswordFuture,
                statsFuture: _statsFuture,
                onRenamed: () => setState(_reloadFutures),
              ),
              const SizedBox(height: 14),
              const _ConnectedListCard(),
            ],
          ),
        ),
      ),
    );
  }
}

/// 白底信息卡（与奶油脚手架形成对比）。
BoxDecoration get _surfaceCard => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.06),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ],
    );

/// 上框：身份头 + IP/配对胶囊 + NAS 窄条 + 次要环形指标。
class _LocalHeroCard extends StatefulWidget {
  const _LocalHeroCard({
    required this.identityFuture,
    required this.pairingPasswordFuture,
    required this.statsFuture,
    this.onRenamed,
  });

  final Future<DeviceIdentity> identityFuture;
  final Future<String> pairingPasswordFuture;
  final Future<LocalSystemStats> statsFuture;
  final VoidCallback? onRenamed;

  @override
  State<_LocalHeroCard> createState() => _LocalHeroCardState();
}

class _LocalHeroCardState extends State<_LocalHeroCard> {
  bool _nasEnabled = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: _surfaceCard,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FutureBuilder<DeviceIdentity>(
            future: widget.identityFuture,
            builder: (context, snapshot) {
              final identity = snapshot.data;
              final name = identity?.deviceName ?? '…';
              final brand = identity?.brand.trim() ?? '';
              final model = identity?.model.trim() ?? '';
              final subtitle = [
                if (brand.isNotEmpty) brand,
                if (model.isNotEmpty) model,
              ].join(' · ');
              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _promptRename(context, identity),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                ),
                          ),
                          if (subtitle.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    fontSize: 13,
                                    color: const Color(0xFF8B867C),
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Icon(
                        Icons.edit_outlined,
                        size: 16,
                        color: Color(0xFFB0ADA6),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          _ActionChip(
            icon: Icons.dns_outlined,
            label: _nasEnabled ? 'NAS 服务 · 开' : 'NAS 服务 · 关',
            onTap: () => _showNasDetailSheet(context),
          ),
          const SizedBox(height: 8),
          FutureBuilder<String>(
            future: widget.pairingPasswordFuture,
            builder: (context, snapshot) {
              final password = snapshot.data ?? '';
              return _ActionChip(
                icon: Icons.link_rounded,
                label: '连接',
                onTap: () => _showPairingSheet(context, password),
              );
            },
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<String>(
            valueListenable: serviceLocator.hostAddressListenable,
            builder: (context, address, _) {
              return _ActionChip(
                icon: Icons.wifi_outlined,
                label: address.isNotEmpty && address != '0.0.0.0'
                    ? address
                    : '局域网 IP',
                onTap: () => _showLocalAddressPicker(context),
                onLongPress: () {
                  if (address.isNotEmpty && address != '0.0.0.0') {
                    Clipboard.setData(ClipboardData(text: address));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制 IP')),
                    );
                  }
                },
              );
            },
          ),
          const SizedBox(height: 18),
          const Divider(height: 1, color: Color(0xFFE7E3DA)),
          const SizedBox(height: 18),
          FutureBuilder<LocalSystemStats>(
            future: widget.statsFuture,
            builder: (context, snapshot) {
              final stats = snapshot.data ?? LocalSystemStats.empty;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _CompactMetric(
                        title: '内存',
                        progress: stats.memUsedRatio,
                        percentLabel: stats.memTotalBytes > 0
                            ? '${(stats.memUsedRatio * 100).round()}%'
                            : '—',
                        sizeLabel: stats.memTotalBytes > 0
                            ? '${_formatBytes(stats.memUsedBytes)}/${_formatBytes(stats.memTotalBytes)}'
                            : '—/—',
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _CompactMetric(
                        title: '存储',
                        progress: stats.storageUsedRatio,
                        percentLabel: stats.storageTotalBytes > 0
                            ? '${(stats.storageUsedRatio * 100).round()}%'
                            : '—',
                        sizeLabel: stats.storageTotalBytes > 0
                            ? '${_formatBytes(stats.storageUsedBytes)}/${_formatBytes(stats.storageTotalBytes)}'
                            : '—/—',
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _promptRename(
    BuildContext context,
    DeviceIdentity? identity,
  ) async {
    final controller = TextEditingController(text: identity?.deviceName ?? '');
    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('修改设备名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '新名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              Navigator.of(dialogContext).pop(value.isEmpty ? null : value);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (newName == null || newName.isEmpty) return;
    await serviceLocator.deviceIdentityService.rename(newName);
    widget.onRenamed?.call();
  }

  Future<void> _showNasDetailSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: StatefulBuilder(
            builder: (context, setSheetState) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'NAS 服务',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '开启后对外提供文件共享能力（阶段 3 接入真实逻辑）',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 18),
                    Material(
                      color: const Color(0xFFF5F4F1),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.dns_outlined,
                              size: 22,
                              color: Color(0xFF3D8A5A),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '启用 NAS',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF1A1918),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _nasEnabled ? '当前已开启' : '当前已关闭',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF8B867C),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: _nasEnabled,
                              onChanged: (value) {
                                setState(() => _nasEnabled = value);
                                setSheetState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _showPairingSheet(
    BuildContext context,
    String password,
  ) async {
    await serviceLocator.ensureHostRunning();
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
            child: FutureBuilder<PairingPayload>(
              future: () async {
                await serviceLocator.refreshLocalAddress();
                final host = await serviceLocator.pairingHostService();
                return host.buildQrPayload();
              }(),
              builder: (context, snapshot) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '配对本机',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '对方可扫码，或在设备页输入下方密码',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    if (snapshot.connectionState != ConnectionState.done)
                      const SizedBox(
                        height: 200,
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (snapshot.hasError || snapshot.data == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          '二维码生成失败：${snapshot.error ?? '未知错误'}',
                          style: Theme.of(context).textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      )
                    else ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF5F4F1),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: QrImageView(
                          data: snapshot.data!.encode(),
                          size: 188,
                          backgroundColor: const Color(0xFFF5F4F1),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '${snapshot.data!.host}:${snapshot.data!.port}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: const Color(0xFF8B867C),
                            ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Material(
                      color: const Color(0xFFF5F4F1),
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          if (password.isEmpty) return;
                          Clipboard.setData(ClipboardData(text: password));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已复制配对密码')),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.lock_outline,
                                size: 20,
                                color: Color(0xFF8B867C),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '配对密码',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: const Color(0xFF8B867C)),
                              ),
                              const Spacer(),
                              Text(
                                password.isEmpty ? '…' : password,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 2,
                                  color: Color(0xFF1A1918),
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(
                                Icons.copy,
                                size: 16,
                                color: Color(0xFF8B867C),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _showLocalAddressPicker(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: FutureBuilder(
            future: () async {
              await serviceLocator.refreshLocalAddress();
              return serviceLocator.listLocalIpv4();
            }(),
            builder: (context, snapshot) {
              final selected = serviceLocator.hostAddress;
              final candidates = snapshot.data;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                      '选择局域网地址',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      '二维码与附近发现将使用所选 IP。长按胶囊可复制。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (snapshot.connectionState != ConnectionState.done)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (candidates == null || candidates.isEmpty)
                    const ListTile(
                      leading: Icon(Icons.warning_amber_outlined),
                      title: Text('未发现可用 IPv4'),
                    )
                  else
                    for (final c in candidates)
                      ListTile(
                        leading: Icon(
                          c.address == selected
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                        ),
                        title: Text(c.address),
                        subtitle: Text(c.interfaceName),
                        selected: c.address == selected,
                        onTap: () async {
                          await serviceLocator.selectLocalAddress(c.address);
                          if (sheetContext.mounted) {
                            Navigator.of(sheetContext).pop();
                          }
                        },
                      ),
                  ListTile(
                    leading: const Icon(Icons.refresh),
                    title: const Text('重新检测网卡'),
                    onTap: () async {
                      await serviceLocator.refreshLocalAddress();
                      if (sheetContext.mounted) {
                        Navigator.of(sheetContext).pop();
                        await _showLocalAddressPicker(context);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF5F4F1),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 18, color: const Color(0xFF3D8A5A)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1A1918),
                  ),
                ),
              ),
              const Icon(
                Icons.expand_more,
                size: 18,
                color: Color(0xFF8B867C),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 指标：标题在上、环心百分比、下方具体容量如 3.4GB/11GB。
class _CompactMetric extends StatelessWidget {
  const _CompactMetric({
    required this.title,
    required this.progress,
    required this.percentLabel,
    required this.sizeLabel,
  });

  final String title;
  final double progress;
  final String percentLabel;
  final String sizeLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF8B867C),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: 64,
          height: 64,
          child: CustomPaint(
            painter: _RingPainter(
              progress: progress.clamp(0.0, 1.0),
              color: const Color(0xFF3D8A5A),
              track: const Color(0xFFE8F3EB),
            ),
            child: Center(
              child: Text(
                percentLabel,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF3D8A5A),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          sizeLabel,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFF1A1918),
          ),
        ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.color,
    required this.track,
  });

  final double progress;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 3.5;
    const stroke = 5.0;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = track
        ..strokeWidth = stroke
        ..style = PaintingStyle.stroke,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -3.141592653589793 / 2,
      2 * 3.141592653589793 * progress,
      false,
      Paint()
        ..color = color
        ..strokeWidth = stroke
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)}KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    final mb = bytes / (1024 * 1024);
    return mb >= 100
        ? '${mb.toStringAsFixed(0)}MB'
        : '${mb.toStringAsFixed(1)}MB';
  }
  final gb = bytes / (1024 * 1024 * 1024);
  return gb >= 100
      ? '${gb.toStringAsFixed(0)}GB'
      : '${gb.toStringAsFixed(1)}GB';
}

/// 下框：白底列表，无卡套卡。
class _ConnectedListCard extends StatelessWidget {
  const _ConnectedListCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: _surfaceCard,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
            child: ValueListenableBuilder<List<Peer>>(
              valueListenable: serviceLocator.pairedPeers,
              builder: (context, peers, _) {
                return StreamBuilder<List<OnlinePeer>>(
                  stream: serviceLocator.peerRegistry().onlinePairedStream,
                  initialData: serviceLocator.peerRegistry().onlinePaired,
                  builder: (context, snapshot) {
                    final online = snapshot.data ?? const <OnlinePeer>[];
                    final onlineCount = peers
                        .where(
                          (p) => online.any((o) => o.fingerprint == p.fingerprint),
                        )
                        .length;
                    return Row(
                      children: [
                        Text(
                          '已连接设备',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        const Spacer(),
                        if (peers.isNotEmpty)
                          Text(
                            '在线 $onlineCount',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  fontSize: 12,
                                  color: const Color(0xFF3D8A5A),
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          ValueListenableBuilder<List<Peer>>(
            valueListenable: serviceLocator.pairedPeers,
            builder: (context, peers, _) {
              if (peers.isEmpty) {
                return InkWell(
                  onTap: () => context.go(RoutePaths.devices),
                  child: const Padding(
                    padding: EdgeInsets.fromLTRB(20, 4, 20, 16),
                    child: Text(
                      '暂无 · 去添加',
                      style: TextStyle(
                        fontSize: 13,
                        color: Color(0xFF8B867C),
                      ),
                    ),
                  ),
                );
              }

              return StreamBuilder<List<OnlinePeer>>(
                stream: serviceLocator.peerRegistry().onlinePairedStream,
                initialData: serviceLocator.peerRegistry().onlinePaired,
                builder: (context, snapshot) {
                  final online = snapshot.data ?? const <OnlinePeer>[];
                  final onlineByFp = {
                    for (final o in online) o.fingerprint: o,
                  };
                  return Column(
                    children: [
                      for (var i = 0; i < peers.length; i++) ...[
                        if (i > 0)
                          const Divider(
                            height: 1,
                            indent: 56,
                            color: Color(0xFFE7E3DA),
                          ),
                        _PeerListTile(
                          peer: peers[i],
                          online: onlineByFp[peers[i].fingerprint],
                        ),
                      ],
                    ],
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PeerListTile extends StatelessWidget {
  const _PeerListTile({required this.peer, this.online});

  final Peer peer;
  final OnlinePeer? online;

  @override
  Widget build(BuildContext context) {
    final isOnline = online != null;
    final address =
        online?.address ?? peer.lastSeenAddress ?? '地址未知';

    return InkWell(
      onTap: () {
        if (!isOnline) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('设备离线，无法进入')),
          );
          return;
        }
        context.go(RoutePaths.deviceChatFor(peer.fingerprint));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOnline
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
                    peer.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isOnline
                          ? const Color(0xFF1A1918)
                          : const Color(0xFF9E9E9E),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (peer.model.isNotEmpty) peer.model,
                      address,
                      if (!isOnline) '离线',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isOnline
                          ? const Color(0xFF8B867C)
                          : const Color(0xFFB0ADA6),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: isOnline
                  ? const Color(0xFF8B867C)
                  : const Color(0xFFD0CDC6),
            ),
          ],
        ),
      ),
    );
  }
}
