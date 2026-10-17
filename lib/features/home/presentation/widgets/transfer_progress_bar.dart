import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/task/transfer_task.dart';

/// 贴在底栏上方的传输提示。左右留空并浮起；折叠后保持细条，直到手动展开。
class TransferProgressBar extends StatefulWidget {
  const TransferProgressBar({super.key});

  @override
  State<TransferProgressBar> createState() => _TransferProgressBarState();
}

class _TransferProgressBarState extends State<TransferProgressBar> {
  Timer? _poll;
  Timer? _doneTimer;
  TransferTask? _current;
  int _waiting = 0;
  var _collapsed = false;
  var _sawDownload = false;
  var _sawUpload = false;
  String? _doneText;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(milliseconds: 500), (_) {
      unawaited(_refresh());
    });
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _doneTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final store = await serviceLocator.transferTaskStore();
    final tasks = await store.listRecent();
    final active = [
      for (final task in tasks)
        if (!task.isTerminal && _isFileTransfer(task)) task,
    ];
    final downloads = active.where(_isDownload).toList();
    final uploads = active.where((task) => !_isDownload(task)).toList();
    if (downloads.isNotEmpty) _sawDownload = true;
    if (uploads.isNotEmpty) _sawUpload = true;

    final finished = <String>[];
    if (_sawDownload && downloads.isEmpty) {
      finished.add('下载完成');
      _sawDownload = false;
    }
    if (_sawUpload && uploads.isEmpty) {
      finished.add('上传完成');
      _sawUpload = false;
    }

    TransferTask? current;
    for (final task in active) {
      if (task.state == TransferTaskState.transferring) {
        current = task;
        break;
      }
    }
    current ??= active.isEmpty ? null : active.first;
    if (!mounted) return;

    if (finished.isNotEmpty) {
      _doneTimer?.cancel();
      _doneTimer = Timer(const Duration(seconds: 2), () {
        if (!mounted) return;
        setState(() => _doneText = null);
      });
    }
    setState(() {
      if (finished.isNotEmpty) {
        _doneText = finished.join(' · ');
      }
      _current = current;
      _waiting = current == null ? 0 : active.length - 1;
    });
  }

  bool _isFileTransfer(TransferTask task) =>
      task.type == TransferTaskType.nasDownload ||
      task.type == TransferTaskType.nasUpload ||
      task.type == TransferTaskType.p2pDownload ||
      task.type == TransferTaskType.p2pOffer;

  bool _isDownload(TransferTask task) =>
      task.type == TransferTaskType.nasDownload ||
      task.type == TransferTaskType.p2pDownload;

  @override
  Widget build(BuildContext context) {
    final task = _current;
    final done = _doneText;
    if (task == null && done == null) return const SizedBox.shrink();

    final primary = Theme.of(context).colorScheme.primary;
    final progress = task == null || task.sizeBytes <= 0
        ? null
        : (task.bytesTransferred / task.sizeBytes).clamp(0.0, 1.0);

    final child = done != null
        ? _FloatingCard(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Text(
                done,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1A1918),
                ),
              ),
            ),
          )
        : _collapsed
            ? GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _collapsed = false),
                child: _FloatingCard(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      height: 10,
                      width: double.infinity,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 10,
                        color: primary,
                        backgroundColor: const Color(0xFFE7E3DA),
                      ),
                    ),
                  ),
                ),
              )
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _collapsed = true),
                child: _FloatingCard(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _label(task!),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF1A1918),
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 22,
                              color: Color(0xFF8B867C),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 6,
                            color: primary,
                            backgroundColor: const Color(0xFFE7E3DA),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: AnimatedSize(
        alignment: Alignment.bottomCenter,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        child: child,
      ),
    );
  }

  String _label(TransferTask task) {
    final action = _isDownload(task) ? '正在下载' : '正在上传';
    final extra = _waiting > 0 ? ' · 还有 $_waiting 个' : '';
    return '$action ${task.fileName}$extra';
  }
}

class _FloatingCard extends StatelessWidget {
  const _FloatingCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: child,
      ),
    );
  }
}
