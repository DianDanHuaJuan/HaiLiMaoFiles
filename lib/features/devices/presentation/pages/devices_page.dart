import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/network/peer_address.dart';
import '../../../common/widgets/peer_entry_card.dart';
import '../../../common/widgets/section_header.dart';
import '../widgets/pairing_sheet.dart';

/// 设备页列表级（Tab1 分支根 /devices，doc/04 §4.1）。
class DevicesPage extends StatelessWidget {
  const DevicesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 112),
          children: [
            SectionHeader(
              title: '设备',
              subtitle: '本机文件与已配对伙伴',
              large: true,
              trailing: IconButton(
                icon: const Icon(Icons.add_circle_outline),
                tooltip: '配对',
                onPressed: () => showPairingSheet(context),
              ),
            ),
            const SizedBox(height: 16),
            const _SelfFilesEntry(),
            const SizedBox(height: 28),
            const SectionHeader(title: '已配对'),
            const SizedBox(height: 12),
            const _PairedSection(),
            const SizedBox(height: 28),
            const SectionHeader(title: '附近设备'),
            const SizedBox(height: 12),
            const _NearbySection(),
          ],
        ),
      ),
    );
  }
}

class _SelfFilesEntry extends StatelessWidget {
  const _SelfFilesEntry();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DeviceIdentity>(
      future: serviceLocator.deviceIdentityService.identity,
      builder: (context, snapshot) {
        final name = snapshot.data?.deviceName ?? '本机';
        final model = snapshot.data?.model ?? '';
        return PeerEntryCard(
          title: name,
          primaryText: '我的文件',
          secondaryText: model.isEmpty ? '浏览本机共享区' : '$model · 浏览本机共享区',
          leadingIcon: Icons.folder_outlined,
          isOnline: true,
          statusLabel: '本机',
          trailing: const Icon(Icons.chevron_right, color: Color(0xFF6D6C6A)),
          onTap: () => context.go(RoutePaths.devicesSelfFiles),
        );
      },
    );
  }
}

class _PairedSection extends StatelessWidget {
  const _PairedSection();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Peer>>(
      valueListenable: serviceLocator.pairedPeers,
      builder: (context, peers, _) {
        if (peers.isEmpty) {
          return const _EmptyPairingActions();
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
                  _PairedPeerCard(
                    peer: peer,
                    online: onlineByFp[peer.fingerprint],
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

/// 空态三入口：扫码 / 我的二维码 / 输密码（底层仍走 pairing sheet）。
class _EmptyPairingActions extends StatelessWidget {
  const _EmptyPairingActions();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          child: Ink(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 12),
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
                  '暂无已配对设备',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  '用下面任一方式添加伙伴',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _PairEntryChip(
                        icon: Icons.photo_camera_outlined,
                        label: '扫一扫',
                        onTap: () => showPairingSheet(
                          context,
                          preferredMode: PairingSheetMode.scan,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _PairEntryChip(
                        icon: Icons.qr_code_2,
                        label: '我的二维码',
                        onTap: () => showPairingSheet(
                          context,
                          preferredMode: PairingSheetMode.qrShow,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _PairEntryChip(
                        icon: Icons.password_outlined,
                        label: '输密码',
                        onTap: () => showPairingSheet(
                          context,
                          preferredMode: PairingSheetMode.password,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PairEntryChip extends StatelessWidget {
  const _PairEntryChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFEAF3EC),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          child: Column(
            children: [
              Icon(icon, color: const Color(0xFF3D8A5A), size: 22),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: const Color(0xFF3D8A5A),
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PairedPeerCard extends StatelessWidget {
  const _PairedPeerCard({required this.peer, this.online});

  final Peer peer;
  final OnlinePeer? online;

  @override
  Widget build(BuildContext context) {
    final isOnline = online != null;
    final addressText = online?.address ?? peer.lastSeenAddress ?? '地址未知';
    final hasAddress = PeerAddress.tryParse(
          online?.address ?? peer.lastSeenAddress,
        ) !=
        null;

    return PeerEntryCard(
      title: peer.name,
      primaryText: addressText,
      secondaryText: peer.model,
      isOnline: isOnline,
      statusLabel: isOnline ? '在线' : null,
      trailing: PopupMenuButton<_PeerAction>(
        onSelected: (action) async {
          switch (action) {
            case _PeerAction.open:
              _openPeer(context, isOnline: isOnline, hasAddress: hasAddress);
            case _PeerAction.revoke:
              await _confirmRevoke(context);
          }
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: _PeerAction.open, child: Text('进入')),
          PopupMenuItem(value: _PeerAction.revoke, child: Text('解除配对')),
        ],
      ),
      onTap: () =>
          _openPeer(context, isOnline: isOnline, hasAddress: hasAddress),
      onLongPress: () => _confirmRevoke(context),
    );
  }

  void _openPeer(
    BuildContext context, {
    required bool isOnline,
    required bool hasAddress,
  }) {
    if (!isOnline) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            hasAddress ? '设备离线，无法进入' : '地址未知，等待对方上线后再试',
          ),
        ),
      );
      return;
    }
    context.go(RoutePaths.deviceInteractFor(peer.fingerprint));
  }

  Future<void> _confirmRevoke(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('解除配对'),
        content: Text('确定忘记「${peer.name}」？双方需各自解除后才能重新配对。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('解除'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await serviceLocator.revokePeer(peer.fingerprint);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已解除与「${peer.name}」的配对')),
    );
  }
}

enum _PeerAction { open, revoke }

class _NearbySection extends StatelessWidget {
  const _NearbySection();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<OnlinePeer>>(
      stream: serviceLocator.peerRegistry().nearbyStream,
      initialData: serviceLocator.peerRegistry().nearby,
      builder: (context, snapshot) {
        final nearby = snapshot.data ?? const <OnlinePeer>[];
        if (nearby.isEmpty) {
          return Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: Ink(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE6E2DC)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.wifi_tethering,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '正在搜索附近设备…',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '同一局域网且已打开本 APP 的设备会出现在这里',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return Column(
          children: [
            for (final device in nearby) ...[
              PeerEntryCard(
                title: device.name,
                primaryText: device.address,
                secondaryText: '${device.model} · 未配对',
                leadingIcon: Icons.wifi_tethering,
                isOnline: true,
                statusLabel: '附近',
                trailing: const Icon(Icons.link, color: Color(0xFF3D8A5A)),
                onTap: () {
                  final parsed = PeerAddress.tryParse(device.address);
                  showPairingSheet(
                    context,
                    prefillHost: parsed?.host ?? '',
                    prefillPort: parsed?.port ?? defaultHostPort,
                    preferredMode: PairingSheetMode.password,
                  );
                },
              ),
              const SizedBox(height: 10),
            ],
          ],
        );
      },
    );
  }
}
