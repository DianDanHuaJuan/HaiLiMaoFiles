import 'package:flutter/material.dart';

/// Transfer management. Placeholder in phase 0; transfer_tasks
/// observation lands in phase 4 (doc/03 阶段4).
class TransferPage extends StatelessWidget {
  const TransferPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('传输')),
      body: const Center(child: Text('阶段 4 实现：传输任务管理')),
    );
  }
}
