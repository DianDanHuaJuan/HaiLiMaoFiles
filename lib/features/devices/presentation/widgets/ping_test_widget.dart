import 'package:flutter/material.dart';

import '../../../../app/di/service_locator.dart';

/// 连接测试卡（interact 页 body 占位期使用；阶段 2 被子页容器替代）。
///
/// 信任链路闭环的 UI 证明：peer_api_client（签名 + 证书固定）→
/// 对端 HMAC 中间件验证 → pong 应答回显对端身份。
class PingTestResult extends StatefulWidget {
  const PingTestResult({super.key, required this.fingerprint});

  final String fingerprint;

  @override
  State<PingTestResult> createState() => _PingTestResultState();
}

class _PingTestResultState extends State<PingTestResult> {
  String _status = '未测试';
  String _detail = '';
  bool _running = false;

  Future<void> _runPing() async {
    setState(() {
      _running = true;
      _status = '测试中…';
      _detail = '';
    });
    final stopwatch = Stopwatch()..start();
    final response = await serviceLocator
        .peerApiClient()
        .get(widget.fingerprint, '/api/v1/ping');
    stopwatch.stop();
    if (!mounted) return;
    setState(() {
      _running = false;
      if (response == null) {
        _status = '连接失败';
        _detail = '对端不在线、未配对或验签拒绝';
      } else {
        _status = '连接成功（${stopwatch.elapsedMilliseconds}ms）';
        final data = response.data;
        final server = data is Map<String, dynamic>
            ? data['server'] as Map<String, dynamic>?
            : null;
        final serverName = server?['name'] as String? ?? '';
        final serverModel = server?['model'] as String? ?? '';
        _detail = '对端身份：$serverName（$serverModel）';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('连接测试', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('状态：$_status'),
            if (_detail.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(_detail, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _running ? null : _runPing,
              icon: _running
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check),
              label: const Text('测试连接'),
            ),
            const SizedBox(height: 8),
            Text(
              '验证路径：TLS 证书固定 → Bearer shared secret → 指纹头查表',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
