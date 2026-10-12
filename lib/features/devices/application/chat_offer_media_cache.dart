import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../app/di/service_locator.dart';
import '../../../core/common/app_exception.dart';
import '../../../core/task/transfer_task.dart';

/// 聊天报价媒体缓存：图片原图进缓存可看；下载时晋升公共库（见综合策略 §5）。
///
/// - 单文件上限 [_maxBytesPerFile]
/// - 目录总量上限 [_maxTotalBytes]，超限按 mtime 淘汰
/// - 默认保留约 [_maxAge]
class ChatOfferMediaCache {
  ChatOfferMediaCache({
    this.maxBytesPerFile = _maxBytesPerFile,
    this.maxTotalBytes = _maxTotalBytes,
    this.maxAge = _maxAge,
  });

  static const _maxBytesPerFile = 100 * 1024 * 1024; // 100MB
  static const _maxTotalBytes = 400 * 1024 * 1024; // 400MB
  static const _maxAge = Duration(days: 7);

  final int maxBytesPerFile;
  final int maxTotalBytes;
  final Duration maxAge;

  Future<Directory>? _dirFuture;

  Future<Directory> _dir() {
    return _dirFuture ??= () async {
      final tmp = await getTemporaryDirectory();
      final d = Directory(p.join(tmp.path, 'wenjian_chat_offer_cache'));
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }();
  }

  Future<File> fileFor(String taskId) async {
    final dir = await _dir();
    final safe = taskId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File(p.join(dir.path, safe));
  }

  /// 缓存中已有完整（或按 size 对齐）文件则返回路径。
  Future<String?> cachedPathIfReady(TransferTask task) async {
    final f = await fileFor(task.id);
    if (!await f.exists()) return null;
    final len = await f.length();
    if (len <= 0) return null;
    if (task.sizeBytes > 0 && len < task.sizeBytes) return null;
    return f.path;
  }

  /// 拉取报价原件到缓存；已缓存则直接返回路径。
  Future<String> ensureOriginalCached({
    required TransferTask task,
    void Function(double progress)? onProgress,
  }) async {
    final existing = await cachedPathIfReady(task);
    if (existing != null) return existing;

    if (task.sizeBytes > maxBytesPerFile) {
      throw const AppException(
        code: 'too_large',
        message: '文件较大，请直接下载',
      );
    }

    final dest = await fileFor(task.id);
    if (await dest.exists()) {
      try {
        await dest.delete();
      } catch (_) {}
    }

    final n = await serviceLocator.peerApiClient().downloadToFile(
          task.peerFingerprint,
          '/api/v1/transfer/payload',
          destFile: dest,
          query: {'id': task.id},
          onBytes: (c) {
            final total = task.sizeBytes;
            if (total <= 0) return;
            onProgress?.call((c / total).clamp(0.0, 1.0));
          },
        );
    if (n == null || n <= 0) {
      throw const AppException(code: 'download', message: '预览加载失败');
    }
    await _evictIfNeeded(protectPath: dest.path);
    return dest.path;
  }

  Future<void> _evictIfNeeded({String? protectPath}) async {
    final dir = await _dir();
    final cutoff =
        DateTime.now().subtract(maxAge).millisecondsSinceEpoch;
    final files = <File>[];
    await for (final e in dir.list(followLinks: false)) {
      if (e is! File || e.path.endsWith('.part')) continue;
      files.add(e);
    }

    final stats = <File, FileStat>{};
    for (final f in files) {
      try {
        stats[f] = await f.stat();
      } catch (_) {}
    }

    // 先按年龄删
    for (final f in List<File>.from(files)) {
      final st = stats[f];
      if (st == null) continue;
      if (st.modified.millisecondsSinceEpoch >= cutoff) continue;
      if (protectPath != null && p.equals(f.path, protectPath)) continue;
      try {
        await f.delete();
        files.remove(f);
        stats.remove(f);
      } catch (_) {}
    }

    var total = 0;
    for (final st in stats.values) {
      total += st.size;
    }
    if (total <= maxTotalBytes) return;

    final ordered = stats.entries.toList()
      ..sort(
        (a, b) => a.value.modified.compareTo(b.value.modified),
      );
    for (final e in ordered) {
      if (total <= maxTotalBytes) break;
      if (protectPath != null && p.equals(e.key.path, protectPath)) {
        continue;
      }
      try {
        await e.key.delete();
        total -= e.value.size;
      } catch (_) {}
    }
  }
}
