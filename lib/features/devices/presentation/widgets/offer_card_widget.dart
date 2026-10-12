import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/task/transfer_task.dart';
import '../../application/chat_offer_media_cache.dart';
import '../../domain/entities/chat_message.dart';

/// 报价卡：图/视频小缩略图（无文件名、无列表内下载）；其它文件显示文件名 + 下载。
class OfferCardWidget extends StatefulWidget {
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
  State<OfferCardWidget> createState() => _OfferCardWidgetState();
}

class _OfferCardWidgetState extends State<OfferCardWidget> {
  String? _thumbPath;
  var _resolving = false;

  @override
  void initState() {
    super.initState();
    _resolveThumb();
  }

  @override
  void didUpdateWidget(covariant OfferCardWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task?.id != widget.task?.id ||
        oldWidget.task?.localPath != widget.task?.localPath ||
        oldWidget.task?.state != widget.task?.state) {
      _resolveThumb();
    }
  }

  Future<void> _resolveThumb() async {
    final task = widget.task;
    if (task == null || !_isImageName(task.fileName)) {
      if (mounted) setState(() => _thumbPath = null);
      return;
    }
    final local = task.localPath;
    if (local != null && local.isNotEmpty && File(local).existsSync()) {
      if (mounted) setState(() => _thumbPath = local);
      return;
    }
    if (_resolving) return;
    _resolving = true;
    try {
      final cache = ChatOfferMediaCache();
      final cached = await cache.cachedPathIfReady(task);
      if (cached != null) {
        if (mounted) setState(() => _thumbPath = cached);
        return;
      }
      if (task.type == TransferTaskType.p2pDownload &&
          (task.state == TransferTaskState.offered ||
              task.state == TransferTaskState.failed) &&
          task.sizeBytes > 0 &&
          task.sizeBytes <= 100 * 1024 * 1024) {
        try {
          final path = await cache.ensureOriginalCached(task: task);
          if (mounted) setState(() => _thumbPath = path);
        } catch (_) {}
      }
    } finally {
      _resolving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final mine = widget.message.direction == ChatDirection.outbound;
    final task = widget.task;
    final state = task?.state ?? TransferTaskState.offered;
    final name = task?.fileName ?? '文件';
    final size = task == null ? '' : _formatSize(task.sizeBytes);
    final isImage = _isImageName(name);
    final isVideo = _isVideoName(name);
    final isMedia = isImage || isVideo;
    // 图/视频：下载只在全屏预览；列表仅其它文件显示下载。
    final showListDownload = !isMedia && widget.onAccept != null;

    if (isMedia) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: widget.onOpenPreview,
          child: Column(
            crossAxisAlignment:
                mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (isImage && _thumbPath != null)
                _MediaThumb(path: _thumbPath!)
              else
                _MediaPlaceholder(isVideo: isVideo),
              if (state == TransferTaskState.transferring &&
                  task != null &&
                  task.sizeBytes > 0) ...[
                const SizedBox(height: 6),
                SizedBox(
                  width: 120,
                  child: LinearProgressIndicator(
                    value: (task.bytesTransferred / task.sizeBytes)
                        .clamp(0.0, 1.0),
                  ),
                ),
              ],
              if (state == TransferTaskState.failed &&
                  task?.errorMessage != null) ...[
                const SizedBox(height: 4),
                Text(
                  task!.errorMessage!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.68,
      ),
      child: Material(
        color: const Color(0xFFEAF3EC),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onOpenPreview,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.insert_drive_file_outlined,
                      color: Theme.of(context).colorScheme.primary,
                      size: 36,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: Theme.of(context).textTheme.titleSmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (size.isNotEmpty)
                            Text(
                              size,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _statusLabel(state, mine: mine),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (showListDownload) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: widget.busy ? null : widget.onAccept,
                      child: Text(
                        widget.busy
                            ? '接收中…'
                            : state == TransferTaskState.failed
                                ? '重试接收'
                                : '下载',
                      ),
                    ),
                  ),
                ],
                if (state == TransferTaskState.transferring &&
                    task != null &&
                    task.sizeBytes > 0) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: (task.bytesTransferred / task.sizeBytes)
                        .clamp(0.0, 1.0),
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
    );
  }

  bool _isImageName(String name) {
    final lower = name.toLowerCase();
    const images = ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic'];
    return images.any(lower.endsWith);
  }

  bool _isVideoName(String name) {
    final lower = name.toLowerCase();
    const videos = ['.mp4', '.mov', '.mkv', '.webm', '.avi', '.m4v', '.3gp'];
    return videos.any(lower.endsWith);
  }

  String _statusLabel(TransferTaskState state, {required bool mine}) {
    switch (state) {
      case TransferTaskState.offered:
        return mine ? '等待对方确认' : '待下载';
      case TransferTaskState.accepted:
        return '已确认';
      case TransferTaskState.transferring:
        return '传输中…';
      case TransferTaskState.done:
        return mine ? '对方已接收' : '已保存';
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

/// 小缩略图（约一格预览大小，勿撑满气泡宽）。
class _MediaThumb extends StatelessWidget {
  const _MediaThumb({required this.path});

  final String path;

  static const double _edge = 120;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = (_edge * dpr).round().clamp(96, 256);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: _edge,
        height: _edge,
        child: Image.file(
          File(path),
          fit: BoxFit.cover,
          width: _edge,
          height: _edge,
          cacheWidth: cacheW,
          filterQuality: FilterQuality.low,
          errorBuilder: (_, error, stackTrace) => const ColoredBox(
            color: Color(0xFFD8E5DB),
            child: Center(child: Icon(Icons.broken_image_outlined)),
          ),
        ),
      ),
    );
  }
}

class _MediaPlaceholder extends StatelessWidget {
  const _MediaPlaceholder({required this.isVideo});

  final bool isVideo;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(
        color: const Color(0xFFEAF3EC),
        child: SizedBox(
          width: _MediaThumb._edge,
          height: _MediaThumb._edge,
          child: Icon(
            isVideo ? Icons.videocam_outlined : Icons.image_outlined,
            color: Theme.of(context).colorScheme.primary,
            size: 36,
          ),
        ),
      ),
    );
  }
}
