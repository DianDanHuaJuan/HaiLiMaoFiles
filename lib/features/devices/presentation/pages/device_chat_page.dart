import 'package:flutter/material.dart';

/// chat 子页（/devices/:peerId/chat，doc/04 §4.4）。
///
/// 气泡聊天 + 报价卡状态机②（offered→accepted→transferring→done/
/// failed/cancelled/expired）。阶段 2 实现（device_chat_cubit +
/// offer_card/chat_bubble widgets）。
class DeviceChatPage extends StatelessWidget {
  const DeviceChatPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('聊天')),
      body: const Center(child: Text('聊天互传建设中（阶段 2）')),
    );
  }
}
