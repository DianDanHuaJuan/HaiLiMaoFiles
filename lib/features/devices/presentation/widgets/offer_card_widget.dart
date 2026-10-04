import 'package:flutter/material.dart';

import '../../../../core/task/transfer_task.dart';
import '../../domain/entities/chat_message.dart';

/// 报价卡状态机②：offered → accepted/transferring → done/failed/expired。
class OfferCardWidget extends StatelessWidget {
  const OfferCardWidget({
    super.key,
    required this.message,
    required this.task,
    this.onAccept,
    this.onOpenPreview,
    this.busy = false,
  });

  final ChatMessage message;
  final TransferTask? task;
  final VoidCallback? onAccept;
  final VoidCallback? onOpenPreview;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final mine = message.direction == ChatDirection.outbound;
    final state = task?.state ?? TransferTaskState.offered;
    final name = task?.fileName ?? '文件';
    final size = task == null ? '' : _formatSize(task!.sizeBytes);

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.82,
        ),
        child: Material(
          color: const Color(0xFFEAF3EC),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onOpenPreview,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _fileIcon(),
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        style: Theme.of(context).textTheme.titleMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                if (size.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(size, style: Theme.of(context).textTheme.bodySmall),
                ],
                const SizedBox(height: 8),
                Text(
                  _statusLabel(state, mine: mine),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (onAccept != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: busy ? null : onAccept,
                      child: Text(
                        busy
                            ? '接收中…'
                            : state == TransferTaskState.failed
                                ? '重试接收'
                                : '确认接收',
                      ),
                    ),
                  ),
                ],
                if (state == TransferTaskState.transferring &&
                    task != null &&
                    task!.sizeBytes > 0) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: (task!.bytesTransferred / task!.sizeBytes)
                        .clamp(0.0, 1.0),
                  ),
                ],
                if (onOpenPreview != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '点按预览',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ] else if (task?.localPath != null &&
                    state == TransferTaskState.done) ...[
                  const SizedBox(height: 6),
                  Text(
                    '已保存：${task!.localPath}',
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (task?.errorMessage != null &&
                    state == TransferTaskState.failed) ...[
                  const SizedBox(height: 6),
                  Text(
                    task!.errorMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                  ),
                ],
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }

  IconData _fileIcon() {
    final name = task?.fileName ?? '';
    final i = name.lastIndexOf('.');
    final ext = i < 0 ? '' : name.substring(i + 1).toLowerCase();
    const images = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'};
    const videos = {'mp4', 'mkv', 'avi', 'mov', 'webm', '3gp'};
    if (images.contains(ext)) return Icons.image_outlined;
    if (videos.contains(ext)) return Icons.videocam_outlined;
    return Icons.insert_drive_file_outlined;
  }

  String _statusLabel(TransferTaskState state, {required bool mine}) {
    switch (state) {
      case TransferTaskState.offered:
        return mine ? '等待对方确认' : '待确认接收';
      case TransferTaskState.accepted:
        return '已确认';
      case TransferTaskState.transferring:
        return '传输中…';
      case TransferTaskState.done:
        return mine ? '对方已接收' : '已接收';
      case TransferTaskState.failed:
        return '失败';
      case TransferTaskState.cancelled:
        return '已取消';
      case TransferTaskState.expired:
        return '已过期';
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
