import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../../app/di/service_locator.dart';
import '../../../core/network/peer_api_client.dart';
import '../../../core/task/transfer_task.dart';
import '../../nas/data/api/services/thumbnail_service.dart';

/// 互传视频封面：系统媒体库缩略图优先，否则现场抽帧；对端拉 poster。
///
/// 磁盘 poster 仅服务未下载入站；条数上限见 [maxPosterFiles]。
class ChatOfferPoster {
  ChatOfferPoster({
    ThumbnailService? thumbnails,
    PeerApiClient? api,
    this.maxPosterFiles = 150,
  })  : _thumbs = thumbnails,
        _api = api;

  /// 未下载封面磁盘条数上限（超限按 mtime 淘汰最旧）。
  final int maxPosterFiles;

  ThumbnailService? _thumbs;
  PeerApiClient? _api;

  ThumbnailService get _thumbnailService =>
      _thumbs ??= serviceLocator.thumbnailService();

  PeerApiClient get _peerApi => _api ??= serviceLocator.peerApiClient();

  static bool isVideoFileName(String name) {
    final lower = name.toLowerCase();
    const videos = ['.mp4', '.mov', '.mkv', '.webm', '.avi', '.m4v', '.3gp'];
    return videos.any(lower.endsWith);
  }

  Future<Directory> _dir() async {
    final root = await getTemporaryDirectory();
    final dir = Directory(p.join(root.path, 'chat_poster'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> posterFile(String taskId) async {
    final dir = await _dir();
    return File(p.join(dir.path, '$taskId.jpg'));
  }

  Future<String?> cachedPathIfReady(String taskId) async {
    final f = await posterFile(taskId);
    if (await f.exists() && await f.length() > 0) return f.path;
    return null;
  }

  /// 发送方：生成并缓存封面。
  Future<String?> ensureLocalPoster({
    required TransferTask task,
    String? mediaAssetId,
  }) async {
    if (!isVideoFileName(task.fileName)) return null;
    final existing = await cachedPathIfReady(task.id);
    if (existing != null) return existing;

    Uint8List? bytes;
    final assetId = mediaAssetId?.trim();
    if (assetId != null && assetId.isNotEmpty) {
      bytes = await _thumbFromMediaStore(assetId);
    }
    final path = task.localPath;
    if ((bytes == null || bytes.isEmpty) &&
        path != null &&
        path.isNotEmpty &&
        await File(path).exists()) {
      bytes = await _thumbnailService.thumbnailFor(File(path), maxPx: 256);
    }
    if (bytes == null || bytes.isEmpty) return null;

    final out = await posterFile(task.id);
    await out.writeAsBytes(bytes, flush: true);
    await _evictOverCount(protectPath: out.path);
    return out.path;
  }

  /// 已下载后删磁盘 poster；气泡改为对 localPath 抽帧 / 系统库。
  Future<void> discard(String taskId) async {
    try {
      final f = await posterFile(taskId);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 对已落盘视频抽一帧（内存字节，不强制写 poster）。
  Future<Uint8List?> thumbBytesForLocalFile(String absolutePath) async {
    if (absolutePath.isEmpty) return null;
    final file = File(absolutePath);
    if (!await file.exists()) return null;
    try {
      return await _thumbnailService.thumbnailFor(file, maxPx: 256);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _thumbFromMediaStore(String assetId) async {
    try {
      final entity = await AssetEntity.fromId(assetId);
      if (entity == null) return null;
      final data = await entity.thumbnailDataWithSize(
        const ThumbnailSize(256, 256),
        quality: 82,
      );
      if (data == null || data.isEmpty) return null;
      return data;
    } catch (_) {
      return null;
    }
  }

  /// 接收方：拉取对端 poster。
  Future<String?> ensureRemotePoster(TransferTask task) async {
    if (!isVideoFileName(task.fileName)) return null;
    final existing = await cachedPathIfReady(task.id);
    if (existing != null) return existing;

    final dest = await posterFile(task.id);
    final n = await _peerApi.downloadToFile(
      task.peerFingerprint,
      '/api/v1/transfer/poster',
      destFile: dest,
      query: {'id': task.id},
    );
    if (n == null || n <= 0 || !await dest.exists()) {
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
      return null;
    }
    await _evictOverCount(protectPath: dest.path);
    return dest.path;
  }

  Future<void> _evictOverCount({String? protectPath}) async {
    try {
      final dir = await _dir();
      final files = <File>[];
      await for (final e in dir.list(followLinks: false)) {
        if (e is File && e.path.toLowerCase().endsWith('.jpg')) {
          files.add(e);
        }
      }
      if (files.length <= maxPosterFiles) return;
      final stats = <File, FileStat>{};
      for (final f in files) {
        try {
          stats[f] = await f.stat();
        } catch (_) {}
      }
      final ordered = stats.keys.toList()
        ..sort(
          (a, b) => stats[a]!.modified.compareTo(stats[b]!.modified),
        );
      var count = files.length;
      for (final f in ordered) {
        if (count <= maxPosterFiles) break;
        if (protectPath != null && p.equals(f.path, protectPath)) continue;
        try {
          await f.delete();
          count--;
        } catch (_) {}
      }
    } catch (_) {}
  }
}
