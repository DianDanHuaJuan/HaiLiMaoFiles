import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/identity/peer.dart';
import '../../../common/widgets/settings_entry_tile.dart';
import '../widgets/ping_test_widget.dart';

/// 设备页详情级容器（Tab1 子路由 /devices/:peerId，doc/04 §4.3）。
///
/// 成品壳：入口卡片 + 次要区域保留 ping；互传正文阶段 2。
class DeviceInteractPage extends StatelessWidget {
  const DeviceInteractPage({super.key, required this.peerId});

  final String peerId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () => context.go(RoutePaths.devices),
        ),
        title: FutureBuilder<Peer?>(
          future: serviceLocator
              .peerRepository()
              .then((repo) => repo.findByFingerprint(peerId)),
          builder: (context, snapshot) =>
              Text(snapshot.data?.name ?? '设备 ${peerId.substring(0, 8)}'),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) async {
              if (value != 'revoke') return;
              final peer = await serviceLocator
                  .peerRepository()
                  .then((repo) => repo.findByFingerprint(peerId));
              final name = peer?.name ?? '该设备';
              if (!context.mounted) return;
              final ok = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('解除配对'),
                  content: Text('确定忘记「$name」？'),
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
              await serviceLocator.revokePeer(peerId);
              if (!context.mounted) return;
              context.go(RoutePaths.devices);
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'revoke', child: Text('解除配对')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Text(
            '与设备互动',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: 26,
                ),
          ),
          const SizedBox(height: 6),
          Text(
            '聊天互传与文件浏览将在后续阶段接入',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          SettingsEntryTile(
            icon: Icons.chat_bubble_outline,
            title: '聊天',
            subtitle: '文字与文件报价（阶段 2）',
            onTap: () => context.go(RoutePaths.deviceChatFor(peerId)),
          ),
          const SizedBox(height: 10),
          SettingsEntryTile(
            icon: Icons.folder_outlined,
            title: '文件',
            subtitle: '浏览对方共享区（阶段 4）',
            onTap: () => context.go(RoutePaths.deviceFilesFor(peerId)),
          ),
          const SizedBox(height: 28),
          Text(
            '连接测试',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: Ink(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE6E2DC)),
              ),
              child: PingTestResult(fingerprint: peerId),
            ),
          ),
        ],
      ),
    );
  }
}
