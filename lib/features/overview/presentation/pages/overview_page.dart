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
import '../../../common/widgets/peer_entry_card.dart';

/// 概览页：仅「本机信息」+「已连接设备」两框（视觉对齐旧客户端 dashboard）。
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
    _identityFuture = serviceLocator.deviceIdentityService.identity;
    _pairingPasswordFuture =
        serviceLocator.pairingHostService().then((h) => h.pairingPassword());
    _statsFuture = LocalSystemStatsSource().read();
  }

  Future<void> _refresh() async {
    setState(() {
      _identityFuture = serviceLocator.deviceIdentityService.identity;
      _pairingPasswordFuture =
          serviceLocator.pairingHostService().then((h) => h.pairingPassword());
      _statsFuture = LocalSystemStatsSource().read();
    });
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
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 112),
            children: [
              Text(
                '概览',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontSize: 28,
                    ),
              ),
              const SizedBox(height: 20),
              _LocalDeviceCard(
                identityFuture: _identityFuture,
                pairingPasswordFuture: _pairingPasswordFuture,
                statsFuture: _statsFuture,
              ),
              const SizedBox(height: 16),
              const _ConnectedDevicesCard(),
            ],
          ),
        ),
      ),
    );
  }
}

/// 信息卡统一悬浮阴影（强化层次）。
const _cardShadow = [
  BoxShadow(
    color: Color(0x14000000),
    blurRadius: 20,
    offset: Offset(0, 8),
  ),
  BoxShadow(
    color: Color(0x0A000000),
    blurRadius: 6,
    offset: Offset(0, 2),
  ),
];

/// 本机信息栏：型号 / 品牌 / IP / 配对密码 / NAS + 底部双环形图。
class _LocalDeviceCard extends StatefulWidget {
  const _LocalDeviceCard({
    required this.identityFuture,
    required this.pairingPasswordFuture,
    required this.statsFuture,
  });

  final Future<DeviceIdentity> identityFuture;
  final Future<String> pairingPasswordFuture;
  final Future<LocalSystemStats> statsFuture;

  @override
  State<_LocalDeviceCard> createState() => _LocalDeviceCardState();
}

class _LocalDeviceCardState extends State<_LocalDeviceCard> {
  bool _nasEnabled = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F4F1),
        borderRadius: BorderRadius.circular(16),
        boxShadow: _cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '本机信息',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 16),
          FutureBuilder<DeviceIdentity>(
            future: widget.identityFuture,
            builder: (context, snapshot) {
              final identity = snapshot.data;
              return Column(
                children: [
                  _InfoRow(
                    icon: Icons.phone_android_outlined,
                    label: '型号',
                    value: identity?.model.isNotEmpty == true
                        ? identity!.model
                        : '未知',
                  ),
                  const SizedBox(height: 12),
                  _InfoRow(
                    icon: Icons.branding_watermark_outlined,
                    label: '品牌',
                    value: identity?.brand.isNotEmpty == true
                        ? identity!.brand
                        : '未知',
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<String>(
            valueListenable: serviceLocator.hostAddressListenable,
            builder: (context, address, _) => InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _showLocalAddressPicker(context),
              onLongPress: () {
                if (address.isNotEmpty && address != '0.0.0.0') {
                  Clipboard.setData(ClipboardData(text: address));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制 IP')),
                  );
                }
              },
              child: _InfoRow(
                icon: Icons.wifi_outlined,
                label: '局域网IP',
                value: address.isNotEmpty ? address : '未知',
                trailing: const Icon(
                  Icons.expand_more,
                  size: 18,
                  color: Color(0xFF8B867C),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FutureBuilder<String>(
            future: widget.pairingPasswordFuture,
            builder: (context, snapshot) {
              final password = snapshot.data ?? '…';
              return InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => _showPairingQrSheet(context),
                onLongPress: () {
                  if (password.isNotEmpty && password != '…') {
                    Clipboard.setData(ClipboardData(text: password));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制配对密码')),
                    );
                  }
                },
                child: _InfoRow(
                  icon: Icons.lock_outline,
                  label: '配对密码',
                  value: password,
                  valueStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                    color: Color(0xFF1A1918),
                  ),
                  trailing: const Icon(
                    Icons.expand_more,
                    size: 18,
                    color: Color(0xFF8B867C),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          _NasServiceRow(
            enabled: _nasEnabled,
            onChanged: (value) {
              setState(() => _nasEnabled = value);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    value ? 'NAS 开关将在阶段 3 接入（已记录为开启）' : 'NAS 服务已关闭（占位）',
                  ),
                ),
              );
            },
            onExpand: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('NAS 配置项将在阶段 3 接入')),
              );
            },
          ),
          const SizedBox(height: 20),
          FutureBuilder<LocalSystemStats>(
            future: widget.statsFuture,
            builder: (context, snapshot) {
              final stats = snapshot.data ?? LocalSystemStats.empty;
              return Row(
                children: [
                  Expanded(
                    child: _UsageRing(
                      title: '内存',
                      progress: stats.memUsedRatio,
                      centerLabel: stats.memTotalBytes > 0
                          ? '${(stats.memUsedRatio * 100).toStringAsFixed(0)}%'
                          : '—',
                      usedLabel: _formatBytes(stats.memUsedBytes),
                      totalLabel: _formatBytes(stats.memTotalBytes),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _UsageRing(
                      title: '存储',
                      progress: stats.storageUsedRatio,
                      centerLabel: stats.storageTotalBytes > 0
                          ? '${(stats.storageUsedRatio * 100).toStringAsFixed(0)}%'
                          : '—',
                      usedLabel: _formatBytes(stats.storageUsedBytes),
                      totalLabel: _formatBytes(stats.storageTotalBytes),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showPairingQrSheet(BuildContext context) async {
    await serviceLocator.ensureHostRunning();
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: FutureBuilder<PairingPayload>(
              future: () async {
                await serviceLocator.refreshLocalAddress();
                final host = await serviceLocator.pairingHostService();
                return host.buildQrPayload();
              }(),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const SizedBox(
                    height: 220,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError || snapshot.data == null) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, color: Color(0xFFB64848)),
                      const SizedBox(height: 12),
                      Text(
                        '二维码生成失败',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${snapshot.error ?? '未知错误'}',
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  );
                }
                final payload = snapshot.data!;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '本机连接二维码',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '让对方在设备页「扫一扫」此码完成配对',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: _cardShadow,
                      ),
                      child: QrImageView(
                        data: payload.encode(),
                        size: 200,
                        backgroundColor: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${payload.host}:${payload.port}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: const Color(0xFF8B867C),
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
                      '二维码与附近发现将使用所选 IP。长按可复制。',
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
                      subtitle: Text('请确认已连接 Wi‑Fi 或局域网'),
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

class _NasServiceRow extends StatelessWidget {
  const _NasServiceRow({
    required this.enabled,
    required this.onChanged,
    required this.onExpand,
  });

  final bool enabled;
  final ValueChanged<bool> onChanged;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.hub_outlined, size: 20, color: Color(0xFF8B867C)),
        const SizedBox(width: 12),
        Text(
          'NAS服务',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 14,
                color: const Color(0xFF8B867C),
              ),
        ),
        const Spacer(),
        Switch.adaptive(
          value: enabled,
          onChanged: onChanged,
        ),
        InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onExpand,
          child: const Padding(
            padding: EdgeInsets.all(4),
            child: Icon(
              Icons.expand_more,
              size: 18,
              color: Color(0xFF8B867C),
            ),
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueStyle,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final TextStyle? valueStyle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: const Color(0xFF8B867C)),
        const SizedBox(width: 12),
        Text(
          label,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 14,
                color: const Color(0xFF8B867C),
              ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: valueStyle ??
                Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xFF1A1918),
                    ),
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 4),
          trailing!,
        ],
      ],
    );
  }
}

/// 环形用量图（缩小以适配本机信息栏）。
class _UsageRing extends StatelessWidget {
  const _UsageRing({
    required this.title,
    required this.progress,
    required this.centerLabel,
    required this.usedLabel,
    required this.totalLabel,
  });

  final String title;
  final double progress;
  final String centerLabel;
  final String usedLabel;
  final String totalLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF8B867C),
              ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: 72,
          height: 72,
          child: CustomPaint(
            painter: _CircularProgressPainter(
              progress: progress.clamp(0.0, 1.0),
              color: const Color(0xFF3D8A5A),
              backgroundColor: const Color(0xFFE8F3EB),
              strokeWidth: 7,
            ),
            child: Center(
              child: Text(
                centerLabel,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF3D8A5A),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '已用 $usedLabel',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11,
                color: const Color(0xFF8B867C),
              ),
        ),
        const SizedBox(height: 2),
        Text(
          '共 $totalLabel',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF1A1918),
              ),
        ),
      ],
    );
  }
}

class _CircularProgressPainter extends CustomPainter {
  _CircularProgressPainter({
    required this.progress,
    required this.color,
    required this.backgroundColor,
    this.strokeWidth = 10,
  });

  final double progress;
  final Color color;
  final Color backgroundColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - strokeWidth * 0.7;

    final backgroundPaint = Paint()
      ..color = backgroundColor
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    canvas.drawCircle(center, radius, backgroundPaint);

    final progressPaint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final sweepAngle = 2 * 3.141592653589793 * progress;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -3.141592653589793 / 2,
      sweepAngle,
      false,
      progressPaint,
    );
  }

  @override
  bool shouldRepaint(_CircularProgressPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '—';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes < 1024 * 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  return '${(bytes / (1024 * 1024 * 1024 * 1024)).toStringAsFixed(1)} TB';
}

/// 已连接设备展示栏（单框包裹列表）。
class _ConnectedDevicesCard extends StatelessWidget {
  const _ConnectedDevicesCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F4F1),
        borderRadius: BorderRadius.circular(16),
        boxShadow: _cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '已连接设备',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 16),
          ValueListenableBuilder<List<Peer>>(
            valueListenable: serviceLocator.pairedPeers,
            builder: (context, peers, _) {
              if (peers.isEmpty) {
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => context.go(RoutePaths.devices),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      children: [
                        Icon(
                          Icons.devices_other_outlined,
                          size: 36,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '暂无已连接设备',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '前往「设备」页扫码或输密码配对',
                          style: Theme.of(context).textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ],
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
                        if (i > 0) const SizedBox(height: 10),
                        PeerEntryCard(
                          title: peers[i].name,
                          primaryText: onlineByFp[peers[i].fingerprint]
                                  ?.address ??
                              peers[i].lastSeenAddress ??
                              '地址未知',
                          secondaryText: peers[i].model,
                          isOnline:
                              onlineByFp.containsKey(peers[i].fingerprint),
                          statusLabel:
                              onlineByFp.containsKey(peers[i].fingerprint)
                                  ? '在线'
                                  : null,
                          onTap: () {
                            if (!onlineByFp
                                .containsKey(peers[i].fingerprint)) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('设备离线，无法进入')),
                              );
                              return;
                            }
                            context.go(
                              RoutePaths.deviceChatFor(peers[i].fingerprint),
                            );
                          },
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
