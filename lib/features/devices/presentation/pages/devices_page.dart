import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/network/peer_address.dart';
import '../widgets/pairing_sheet.dart';

/// 设备页列表级（Tab1 分支根 /devices，doc/04 §4.1）。
class DevicesPage extends StatelessWidget {
  const DevicesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('设备'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: '配对',
            onPressed: () => showPairingSheet(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.smartphone),
              title: FutureBuilder<DeviceIdentity>(
                future: serviceLocator.deviceIdentityService.identity,
                builder: (context, snapshot) =>
                    Text(snapshot.data?.deviceName ?? '本机'),
              ),
              subtitle: FutureBuilder<DeviceIdentity>(
                future: serviceLocator.deviceIdentityService.identity,
                builder: (context, snapshot) => Text(
                  '${snapshot.data?.model ?? ''} · 点击浏览我的文件',
                ),
              ),
              trailing: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [Text('我的文件'), Icon(Icons.chevron_right)],
              ),
              onTap: () => context.go(RoutePaths.devicesSelfFiles),
            ),
          ),
          const SizedBox(height: 16),
          const Text('已配对设备', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ValueListenableBuilder<List<Peer>>(
            valueListenable: serviceLocator.pairedPeers,
            builder: (context, peers, _) {
              if (peers.isEmpty) {
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.devices_other),
                    title: const Text('暂无已配对设备'),
                    subtitle: const Text('点击开始配对'),
                    onTap: () => showPairingSheet(context),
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
                      for (final peer in peers)
                        _PairedPeerTile(
                          peer: peer,
                          online: onlineByFp[peer.fingerprint],
                        ),
                    ],
                  );
                },
              );
            },
          ),
          const SizedBox(height: 16),
          const Text('附近设备', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          StreamBuilder<List<OnlinePeer>>(
            stream: serviceLocator.peerRegistry().nearbyStream,
            initialData: serviceLocator.peerRegistry().nearby,
            builder: (context, snapshot) {
              final nearby = snapshot.data ?? const <OnlinePeer>[];
              if (nearby.isEmpty) {
                return const Card(
                  child: ListTile(
                    leading: Icon(Icons.wifi_tethering),
                    title: Text('正在搜索附近设备…'),
                    subtitle: Text('同一局域网且已打开本 APP 的设备会出现在这里'),
                  ),
                );
              }
              return Column(
                children: [
                  for (final device in nearby)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.wifi_tethering),
                        title: Text(device.name),
                        subtitle: Text(
                          '${device.model} · ${device.address} · 未配对',
                        ),
                        trailing: const Icon(Icons.link),
                        onTap: () {
                          final parsed =
                              PeerAddress.tryParse(device.address);
                          showPairingSheet(
                            context,
                            prefillHost: parsed?.host ?? '',
                            prefillPort: parsed?.port ?? defaultHostPort,
                            preferredMode: PairingSheetMode.password,
                          );
                        },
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
}

class _PairedPeerTile extends StatelessWidget {
  const _PairedPeerTile({required this.peer, this.online});

  final Peer peer;
  final OnlinePeer? online;

  @override
  Widget build(BuildContext context) {
    final isOnline = online != null;
    final addressText =
        online?.address ?? peer.lastSeenAddress ?? '地址未知';
    final hasAddress = PeerAddress.tryParse(
          online?.address ?? peer.lastSeenAddress,
        ) !=
        null;
    return Opacity(
      opacity: isOnline ? 1 : 0.55,
      child: Card(
        child: ListTile(
          leading: _OnlineDot(online: isOnline),
          title: Text(peer.name),
          subtitle: Text(
            '${peer.model} · $addressText'
            '${isOnline ? '' : (hasAddress ? ' · 离线' : ' · 等待对方上线')}',
          ),
          trailing: Icon(
            isOnline ? Icons.chevron_right : Icons.cloud_off_outlined,
          ),
          onTap: () {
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
          },
        ),
      ),
    );
  }
}

class _OnlineDot extends StatelessWidget {
  const _OnlineDot({required this.online});

  final bool online;

  @override
  Widget build(BuildContext context) {
    return Icon(
      online ? Icons.circle : Icons.circle_outlined,
      size: 16,
      color: online ? Colors.green : Colors.grey,
    );
  }
}
