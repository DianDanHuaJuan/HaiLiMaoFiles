import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/identity/peer.dart';
import '../widgets/ping_test_widget.dart';

/// 设备页详情级容器（Tab1 子路由 /devices/:peerId，doc/04 §4.3）。
///
/// 进入即定型：对端 announce cap 含 nas → 默认装载 files 子页；否则 chat 子页。
/// chat⇄files 顶栏图标互切（IndexedStack 保活，不丢子页状态）。
/// 当前：连接测试卡（信任链路闭环验证）；阶段 2 接 cap 感知与子页装载。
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
          IconButton(
            icon: const Icon(Icons.chat_bubble_outline),
            tooltip: '聊天',
            onPressed: () => context.go(RoutePaths.deviceChatFor(peerId)),
          ),
          IconButton(
            icon: const Icon(Icons.folder_outlined),
            tooltip: '文件',
            onPressed: () => context.go(RoutePaths.deviceFilesFor(peerId)),
          ),
        ],
      ),
      // 阶段 2：按 cap 默认形态 + IndexedStack 装载 chat/files 子页
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          PingTestResult(fingerprint: peerId),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('互传建设中'),
              subtitle: const Text('阶段 2 接入聊天与文件互传（形态按对端能力）'),
            ),
          ),
        ],
      ),
    );
  }
}
