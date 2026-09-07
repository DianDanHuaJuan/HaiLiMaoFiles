import 'package:flutter/material.dart';

/// Settings. Placeholder in phase 0; network/transfer/about
/// sections land in phase 4 (doc/03 阶段4).
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: const Center(child: Text('阶段 4 实现：网络/传输/关于设置')),
    );
  }
}
