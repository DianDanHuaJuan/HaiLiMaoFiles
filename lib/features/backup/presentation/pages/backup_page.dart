import 'package:flutter/material.dart';

/// Backup plans and runs. Placeholder in phase 0; peer-targeted
/// backup lands in phase 4 (doc/03 阶段4).
class BackupPage extends StatelessWidget {
  const BackupPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('备份')),
      body: const Center(child: Text('阶段 4 实现：备份计划与执行')),
    );
  }
}
