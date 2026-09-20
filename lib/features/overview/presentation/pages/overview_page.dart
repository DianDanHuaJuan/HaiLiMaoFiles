import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../common/widgets/peer_entry_card.dart';
import '../../../common/widgets/section_header.dart';

/// 概览页（Tab0）：旧客户端 dashboard 节奏 + 本项目身份/配对/共享路径。
class OverviewPage extends StatefulWidget {
  const OverviewPage({super.key});

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  late Future<DeviceIdentity> _identityFuture;
  late Future<String> _pairingPasswordFuture;

  static const _sharePathLabel = 'Documents/铥棒共享';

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
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 112),
          children: [
            const SectionHeader(
              title: '概览',
              subtitle: '本机状态与已连接设备',
              large: true,
            ),
            const SizedBox(height: 20),
            _LocalDeviceCard(
              identityFuture: _identityFuture,
              pairingPasswordFuture: _pairingPasswordFuture,
              sharePathLabel: _sharePathLabel,
              onRenamed: _reload,
            ),
            const SizedBox(height: 20),
            const _NasSwitchPlaceholder(),
            const SizedBox(height: 28),
            SectionHeader(
              title: '已连接',
              trailing: TextButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('传输列表建设中（阶段 2）')),
                  );
                },
                child: const Text('传输'),
              ),
            ),
            const SizedBox(height: 12),
            const _ConnectedDevicesSection(),
          ],
        ),
      ),
    );
  }
}

/// NAS 开关占位（阶段 3，不接真逻辑）。
class _NasSwitchPlaceholder extends StatelessWidget {
  const _NasSwitchPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: Ink(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE6E2DC)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF3EC),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.hub_outlined, color: Color(0xFF3D8A5A)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NAS 文件共享',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '阶段 3 接入 · 开关关闭',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: const Color(0xFF6D6C6A),
                        ),
                  ),
                ],
              ),
            ),
            Switch.adaptive(
              value: false,
              onChanged: (_) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('NAS 开关将在阶段 3 接入')),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalDeviceCard extends StatelessWidget {
  const _LocalDeviceCard({
    required this.identityFuture,
    required this.pairingPasswordFuture,
    required this.sharePathLabel,
    this.onRenamed,
  });

  final Future<DeviceIdentity> identityFuture;
  final Future<String> pairingPasswordFuture;
  final String sharePathLabel;
  final VoidCallback? onRenamed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: Ink(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE6E2DC)),
        ),
        child: FutureBuilder<DeviceIdentity>(
          future: identityFuture,
          builder: (context, snapshot) {
            final identity = snapshot.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _promptRename(context, identity),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          identity?.deviceName ?? '…',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      const Icon(Icons.edit_outlined, size: 18),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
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
                  icon: Icons.folder_outlined,
                  label: '共享位置',
                  value: sharePathLabel,
                ),
                const SizedBox(height: 10),
                _placeholderBar(context, label: '内存', valueText: '—'),
                const SizedBox(height: 8),
                _placeholderBar(context, label: '存储', valueText: '—'),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _placeholderBar(
    BuildContext context, {
    required String label,
    required String valueText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const Spacer(),
            Text(valueText, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: 0,
            minHeight: 8,
            backgroundColor: const Color(0xFFE7E3DA),
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.35),
          ),
        ),
      ],
    );
  }

  Widget _infoRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _pairingPasswordRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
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
                style: (Theme.of(context).textTheme.bodyMedium ??
                        const TextStyle())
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

  Widget _ipRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: ValueListenableBuilder<String>(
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
              Flexible(
                child: Text(
                  address,
                  style: Theme.of(context).textTheme.bodyMedium,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.expand_more, size: 18),
            ],
          ),
        ),
      ),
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
    onRenamed?.call();
  }
}

class _ConnectedDevicesSection extends StatelessWidget {
  const _ConnectedDevicesSection();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Peer>>(
      valueListenable: serviceLocator.pairedPeers,
      builder: (context, peers, _) {
        if (peers.isEmpty) {
          return Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => context.go(RoutePaths.devices),
              child: Ink(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE6E2DC)),
                ),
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
                    ),
                  ],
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
                for (final peer in peers) ...[
                  PeerEntryCard(
                    title: peer.name,
                    primaryText:
                        onlineByFp[peer.fingerprint]?.address ??
                            peer.lastSeenAddress ??
                            '地址未知',
                    secondaryText: peer.model,
                    isOnline: onlineByFp.containsKey(peer.fingerprint),
                    statusLabel: onlineByFp.containsKey(peer.fingerprint)
                        ? '在线'
                        : null,
                    onTap: () {
                      if (!onlineByFp.containsKey(peer.fingerprint)) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('设备离线，无法进入')),
                        );
                        return;
                      }
                      context.go(
                        RoutePaths.deviceInteractFor(peer.fingerprint),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            );
          },
        );
      },
    );
  }
}
