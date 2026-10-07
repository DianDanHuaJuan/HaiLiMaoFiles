import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../application/backup_engine.dart';
import '../../domain/backup_models.dart';

/// 文件备份专属页（设置入口；施工方案 §7）。
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  late final BackupEngine _engine;
  List<BackupRun> _history = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _engine = serviceLocator.backupEngine();
    _engine.addListener(_onEngine);
    unawaited(_boot());
  }

  @override
  void dispose() {
    _engine.removeListener(_onEngine);
    super.dispose();
  }

  Future<void> _boot() async {
    await _engine.bootstrap();
    await _reloadHistory();
  }

  void _onEngine() {
    if (!mounted) return;
    setState(() {});
    if (_engine.activeRun == null) {
      unawaited(_reloadHistory());
    }
  }

  Future<void> _reloadHistory() async {
    final list = await _engine.history();
    if (mounted) setState(() => _history = list);
  }

  Future<void> _start() async {
    if (_busy) return;
    final active = _engine.activeRun;
    if (active != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先继续或放弃当前未完成的备份')),
      );
      return;
    }
    final targets = _engine.nasOnlineTargets();
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有在线且已开启 NAS 的设备')),
      );
      return;
    }
    final selected = await showDialog<OnlinePeer>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择备份目标'),
        children: [
          for (final t in targets)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, t),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t.name),
                subtitle: Text(
                  t.model.isEmpty ? t.address : '${t.model} · ${t.address}',
                ),
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;

    setState(() => _busy = true);
    final err = await _engine.startNewBackup(
      peerFingerprint: selected.fingerprint,
      peerName: selected.name,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Future<void> _continue() async {
    setState(() => _busy = true);
    final err = await _engine.continueActive();
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Future<void> _abandon() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('放弃备份'),
        content: const Text('未传完的文件将取消；已传到对端的文件会保留。确定放弃？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('再想想'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('放弃'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    await _engine.abandonActive();
    await _reloadHistory();
    if (!mounted) return;
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final active = _engine.activeRun;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('文件备份'),
        backgroundColor: Colors.white,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          FilledButton.icon(
            onPressed: _busy ? null : _start,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.backup_outlined),
            label: const Text('立即备份'),
          ),
          const SizedBox(height: 8),
          Text(
            '仅备份本机图库中的图片与视频，目标须在线且已开启 NAS。',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (active != null) ...[
            const SizedBox(height: 20),
            _ActiveCard(
              run: active,
              looping: _engine.isRunningLoop,
              onContinue: active.status == BackupRunStatus.paused && !_busy
                  ? _continue
                  : null,
              onAbandon: _busy ? null : _abandon,
            ),
          ],
          if (_engine.lastError != null && active?.status == BackupRunStatus.paused) ...[
            const SizedBox(height: 8),
            Text(
              _engine.lastError!,
              style: TextStyle(color: scheme.error, fontSize: 13),
            ),
          ],
          const SizedBox(height: 28),
          Text(
            '历史记录',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          if (_history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                '暂无备份记录',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            )
          else
            for (final r in _history) _HistoryTile(run: r),
        ],
      ),
    );
  }
}

class _ActiveCard extends StatelessWidget {
  const _ActiveCard({
    required this.run,
    required this.looping,
    this.onContinue,
    this.onAbandon,
  });

  final BackupRun run;
  final bool looping;
  final VoidCallback? onContinue;
  final VoidCallback? onAbandon;

  @override
  Widget build(BuildContext context) {
    final done = run.successCount + run.skippedCount + run.failedCount;
    final progress =
        run.totalCount == 0 ? 0.0 : done / run.totalCount;
    return Card(
      elevation: 0,
      color: const Color(0xFFF0F9F0),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              run.status == BackupRunStatus.paused ? '未完成的备份' : '正在备份',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 4),
            Text('目标：${run.peerName}'),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress.clamp(0.0, 1.0)),
            const SizedBox(height: 6),
            Text(
              '$done / ${run.totalCount}'
              ' · 成功 ${run.successCount}'
              ' · 跳过 ${run.skippedCount}'
              ' · 失败 ${run.failedCount}'
              '${looping ? ' · 传输中' : ''}',
              style: const TextStyle(fontSize: 12, color: Color(0xFF6D6C6A)),
            ),
            if (run.errorMessage != null &&
                run.status == BackupRunStatus.paused) ...[
              const SizedBox(height: 6),
              Text(
                run.errorMessage!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                if (onContinue != null)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onContinue,
                      child: const Text('继续'),
                    ),
                  ),
                if (onContinue != null) const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: onAbandon,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFB54A3C),
                    ),
                    child: const Text('放弃'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.run});

  final BackupRun run;

  @override
  Widget build(BuildContext context) {
    final ended = run.endedAtMs ?? run.startedAtMs;
    final time = DateTime.fromMillisecondsSinceEpoch(ended);
    final stamp =
        '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${run.peerName} · ${run.status.label}'),
      subtitle: Text(
        '$stamp · 共 ${run.totalCount} · 成功 ${run.successCount}'
        ' · 跳过 ${run.skippedCount} · 失败 ${run.failedCount}',
      ),
    );
  }
}
