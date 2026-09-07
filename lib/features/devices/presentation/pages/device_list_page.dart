import 'package:flutter/material.dart';

/// Peer device list. Placeholder in phase 0; discovery and
/// chat transfer land in phase 2 (doc/03 阶段2).
class DeviceListPage extends StatelessWidget {
  const DeviceListPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设备')),
      body: const Center(child: Text('阶段 2 实现：设备发现与聊天互传')),
    );
  }
}
