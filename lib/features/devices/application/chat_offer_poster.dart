import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../../app/di/service_locator.dart';
import '../../../core/network/peer_api_client.dart';
import '../../../core/task/transfer_task.dart';
import '../../nas/data/api/services/thumbnail_service.dart';

/// 互传图/视频气泡封面：优先系统媒体库 thumb，落盘供对端 `/transfer/poster`。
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

  /// 进程内记住相册 AssetEntity.id（任务表无此列；供二次 ensure / Endpoint 使用）。
  static final Map<String, String> _mediaAssetIdByTask = {};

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

  static bool isImageFileName(String name) {
    final lower = name.toLowerCase();
    const images = ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic'];
    return images.any(lower.endsWith);
  }

  static bool isPosterFileName(String name) =>
      isVideoFileName(name) || isImageFileName(name);

  /// 绝对路径 / file URI 不是 MediaStore id（文件管理器曾误把 path 当 id）。
  static bool isLikelyMediaStoreId(String? raw) {
    final id = raw?.trim() ?? '';
    if (id.isEmpty) return false;
    if (id.startsWith('/') || id.startsWith('file:')) return false;
    if (id.length >= 2 && id[1] == ':') return false; // Windows 盘符
    return true;
  }

  static void rememberMediaAssetId(String taskId, String? mediaAssetId) {
    if (!isLikelyMediaStoreId(mediaAssetId)) {
      _mediaAssetIdByTask.remove(taskId);
      return;
    }
    _mediaAssetIdByTask[taskId] = mediaAssetId!.trim();
  }

  static String? rememberedMediaAssetId(String taskId) =>
      _mediaAssetIdByTask[taskId];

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

  /// 发送方：生成并缓存封面（图/视频）。优先系统库，再 path 抽帧/缩放。
  Future<String?> ensureLocalPoster({
    required TransferTask task,
    String? mediaAssetId,
  }) async {
    if (!isPosterFileName(task.fileName)) return null;
    final existing = await cachedPathIfReady(task.id);
    if (existing != null) return existing;

    if (isLikelyMediaStoreId(mediaAssetId)) {
      rememberMediaAssetId(task.id, mediaAssetId);
    }
    final assetId = rememberedMediaAssetId(task.id) ??
        (isLikelyMediaStoreId(mediaAssetId) ? mediaAssetId!.trim() : null);

    Uint8List? bytes;
    if (assetId != null) {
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
    _mediaAssetIdByTask.remove(taskId);
    try {
      final f = await posterFile(taskId);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 对已落盘媒体抽缩略图（内存字节，不强制写 poster）。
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

  /// 接收方：拉取对端 poster；发送方异步生成时带退避重试。
  Future<String?> ensureRemotePoster(TransferTask task) async {
    if (!isPosterFileName(task.fileName)) return null;
    final existing = await cachedPathIfReady(task.id);
    if (existing != null) return existing;

    const delays = <Duration>[
      Duration.zero,
      Duration(milliseconds: 500),
      Duration(milliseconds: 1200),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ];
    final dest = await posterFile(task.id);
    for (final delay in delays) {
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
        final ready = await cachedPathIfReady(task.id);
        if (ready != null) return ready;
      }
      final n = await _peerApi.downloadToFile(
        task.peerFingerprint,
        '/api/v1/transfer/poster',
        destFile: dest,
        query: {'id': task.id},
      );
      if (n != null && n > 0 && await dest.exists() && await dest.length() > 0) {
        await _evictOverCount(protectPath: dest.path);
        return dest.path;
      }
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
    }
    return null;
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
