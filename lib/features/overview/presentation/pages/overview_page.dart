import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';

/// 概览页（Tab0，doc/04 §三）。
///
/// 上区本机卡：真实身份（名称可改、型号、IP 点击复制、配对密码
/// 点击复制——密码配对时对方输入此值）；内存/硬盘占位「—」。
/// 下区已连接设备：peer 表驱动（批次 G1 最小可见性，阶段 2 接
/// PeerRegistry 在线流）。
class OverviewPage extends StatefulWidget {
  const OverviewPage({super.key});

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  late final Future<DeviceIdentity> _identityFuture;
  late final Future<String> _pairingPasswordFuture;

  @override
  void initState() {
    super.initState();
    _identityFuture = serviceLocator.deviceIdentityService.identity;
    _pairingPasswordFuture =
        serviceLocator.pairingHostService().then((h) => h.pairingPassword());
  }

  void _reload() => setState(() {
        _identityFuture = serviceLocator.deviceIdentityService.identity;
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('概览')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _LocalDeviceCard(
            identityFuture: _identityFuture,
            pairingPasswordFuture: _pairingPasswordFuture,
            onRenamed: _reload,
          ),
          const SizedBox(height: 16),
          const _ConnectedDevicesSection(),
        ],
      ),
    );
  }
}

/// 本机卡（04 §3.2：名称点击改名；IP/配对密码点击复制）。
class _LocalDeviceCard extends StatelessWidget {
  const _LocalDeviceCard({
    required this.identityFuture,
    required this.pairingPasswordFuture,
    this.onRenamed,
  });

  final Future<DeviceIdentity> identityFuture;
  final Future<String> pairingPasswordFuture;
  final VoidCallback? onRenamed;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<DeviceIdentity>(
          future: identityFuture,
          builder: (context, snapshot) {
            final identity = snapshot.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _promptRename(context, identity),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          identity?.deviceName ?? '…',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      const Icon(Icons.edit_outlined, size: 18),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _infoRow(
                  context,
                  icon: Icons.category_outlined,
                  label: '型号',
                  value: identity?.model ?? '…',
                ),
                _ipRow(context),
                _pairingPasswordRow(context),
                _infoRow(
                  context,
                  icon: Icons.memory_outlined,
                  label: '内存',
                  value: '—', // 阶段 3：dashboard 数据源
                ),
                _infoRow(
                  context,
                  icon: Icons.storage_outlined,
                  label: '硬盘',
                  value: '—', // 阶段 3：dashboard 数据源
                ),
                const Divider(height: 24),
                // NAS 开关 + 端口/密码下拉：阶段 3 接入（04 §3.2）
                Text(
                  'NAS 服务：阶段 3 接入',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _infoRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const Spacer(),
          Text(value, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }

  /// 配对密码行：密码配对时对方输入此值（点击复制；密码服务首访生成）。
  Widget _pairingPasswordRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: FutureBuilder<String>(
        future: pairingPasswordFuture,
        builder: (context, snapshot) => InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            final password = snapshot.data ?? '';
            if (password.isNotEmpty) {
              Clipboard.setData(ClipboardData(text: password));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制配对密码')),
              );
            }
          },
          child: Row(
            children: [
              Icon(
                Icons.password_outlined,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text('配对密码', style: Theme.of(context).textTheme.bodySmall),
              const Spacer(),
              Text(
                snapshot.data ?? '…',
                style: (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
                    .copyWith(
                  letterSpacing: 2,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.copy, size: 14),
            ],
          ),
        ),
      ),
    );
  }

  /// IP 行：同步缓存值即时显示，探测完成自动刷新（不阻塞整卡）。
  Widget _ipRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: FutureBuilder<String>(
        future: serviceLocator.resolvedAddress,
        initialData: serviceLocator.hostAddress,
        builder: (context, snapshot) => InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            final ip = snapshot.data ?? '';
            if (ip.isNotEmpty && ip != '0.0.0.0') {
              Clipboard.setData(ClipboardData(text: ip));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制 IP')),
              );
            }
          },
          child: Row(
            children: [
              Icon(
                Icons.lan_outlined,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text('局域网 IP', style: Theme.of(context).textTheme.bodySmall),
              const Spacer(),
              Text(
                snapshot.data ?? '…',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(width: 4),
              const Icon(Icons.copy, size: 14),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _promptRename(
    BuildContext context,
    DeviceIdentity? identity,
  ) async {
    final controller = TextEditingController(
      text: identity?.deviceName ?? '',
    );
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
              Navigator.of(dialogContext).pop(
                value.isEmpty ? null : value,
              );
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (newName != null && newName != identity?.deviceName) {
      await serviceLocator.deviceIdentityService.rename(newName);
      onRenamed?.call();
    }
  }
}

/// 下区：已连接设备（peer 表 ∩ announce 在线）。
class _ConnectedDevicesSection extends StatelessWidget {
  const _ConnectedDevicesSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('已连接设备', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        ValueListenableBuilder<List<Peer>>(
          valueListenable: serviceLocator.pairedPeers,
          builder: (context, peers, _) {
            return StreamBuilder<List<OnlinePeer>>(
              stream: serviceLocator.peerRegistry().onlinePairedStream,
              initialData: serviceLocator.peerRegistry().onlinePaired,
              builder: (context, snapshot) {
                final online = snapshot.data ?? const <OnlinePeer>[];
                final onlineByFp = {
                  for (final o in online) o.fingerprint: o,
                };
                final connected = peers
                    .where((p) => onlineByFp.containsKey(p.fingerprint))
                    .toList();

                if (peers.isEmpty || connected.isEmpty) {
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          const Icon(Icons.devices_other, size: 40),
                          const SizedBox(height: 8),
                          Text(
                            peers.isEmpty ? '尚无已连接设备' : '已配对设备均离线',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            peers.isEmpty
                                ? '去「设备」页完成配对后，在线设备将在此展示'
                                : '等待对端上线或检查同一局域网',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (peers.isEmpty) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () => context.go(RoutePaths.devices),
                              icon: const Icon(Icons.add),
                              label: const Text('去配对'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }

                return Column(
                  children: [
                    for (final peer in connected)
                      Card(
                        child: ListTile(
                          leading: const Icon(
                            Icons.circle,
                            size: 16,
                            color: Colors.green,
                          ),
                          title: Text(peer.name),
                          subtitle: Text(
                            '${peer.model} · '
                            '${onlineByFp[peer.fingerprint]?.address ?? peer.lastSeenAddress ?? ''}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => context.go(
                            RoutePaths.deviceInteractFor(peer.fingerprint),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }
}
