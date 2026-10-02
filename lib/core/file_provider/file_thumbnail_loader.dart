import 'dart:io';
import 'dart:typed_data';

import '../../app/di/service_locator.dart';
import '../../features/nas/data/api/handlers/media_and_mgmt_handlers.dart';
import '../image/media_image_cache.dart';
import 'file_entry.dart';

/// 网格缩略图门面：视口调度走 [GridThumbnailCache]，单拉复用同一 LRU。
class FileThumbnailLoader {
  FileThumbnailLoader._();

  static final FileThumbnailLoader instance = FileThumbnailLoader._();

  GridThumbnailCache get cache => GridThumbnailCache.instance;

  Uint8List? peek(FileEntry entry, {required bool isSelf, String? peerFingerprint}) {
    final key = GridThumbnailCache.keyFor(
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      entry: _keyOf(entry),
    );
    return cache.getCached(key);
  }

  /// 视口请求：由 GridView 滚动回调驱动。
  void requestVisibleRange({
    required List<FileEntry> entries,
    required int firstIndex,
    required int lastIndex,
    required bool isSelf,
    String? peerFingerprint,
  }) {
    cache.requestVisible(
      entries: [for (final e in entries) _keyOf(e)],
      firstIndex: firstIndex,
      lastIndex: lastIndex,
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      fetcher: (k) => _fetchKey(
        k,
        isSelf: isSelf,
        peerFingerprint: peerFingerprint,
        maxPx: 192,
      ),
    );
  }

  Future<Uint8List?> load({
    required FileEntry entry,
    required bool isSelf,
    String? peerFingerprint,
    int maxPx = 192,
  }) async {
    if (entry.isDirectory || (!entry.isImage && !entry.isVideo)) {
      return null;
    }
    final key = GridThumbnailCache.keyFor(
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      entry: _keyOf(entry),
      maxPx: maxPx,
    );
    final hit = cache.getCached(key);
    if (hit != null) return hit;
    final bytes = await _fetchKey(
      _keyOf(entry),
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      maxPx: maxPx,
    );
    if (bytes != null && bytes.isNotEmpty) {
      cache.put(key, bytes);
    }
    return bytes;
  }

  FileEntryKey _keyOf(FileEntry e) => FileEntryKey(
        rootId: e.rootId,
        relativePath: e.relativePath,
        isMedia: e.isImage || e.isVideo,
        absolutePath: e.absolutePath,
        contentUri: e.contentUri,
      );

  Future<Uint8List?> _fetchKey(
    FileEntryKey entry, {
    required bool isSelf,
    String? peerFingerprint,
    required int maxPx,
  }) async {
    try {
      if (isSelf) {
        if (entry.rootId == 'library' ||
            (entry.contentUri != null && entry.contentUri!.isNotEmpty)) {
          final lib = serviceLocator.mediaLibraryService();
          final asset = await lib.findByRelativePath(entry.relativePath);
          if (asset != null) {
            return lib.thumbnailFor(asset, maxPx: maxPx);
          }
        }
        final path = entry.absolutePath;
        if (path == null || path.isEmpty) return null;
        final file = File(path);
        if (!await file.exists()) return null;
        return serviceLocator.thumbnailService().thumbnailFor(file, maxPx: maxPx);
      }
      final fp = peerFingerprint;
      if (fp == null || fp.isEmpty) return null;
      final bytes = await serviceLocator.peerApiClient().downloadBytes(
            fp,
            ThumbnailHandler.path,
            query: {
              'rootId': entry.rootId,
              'name': entry.relativePath,
              'max': '$maxPx',
            },
          );
      if (bytes == null || bytes.isEmpty) return null;
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }
}

/// 预览级加载：磁盘缓存 → 网络/本机大缩略图（非原文件）。
class PreviewImageLoader {
  PreviewImageLoader._();
  static final PreviewImageLoader instance = PreviewImageLoader._();

  final PreviewDiskCache disk = PreviewDiskCache();

  Future<Uint8List?> loadPreview({
    required FileEntry entry,
    required bool isSelf,
    String? peerFingerprint,
    int maxPx = 1280,
  }) async {
    final cacheKey = PreviewDiskCache.previewKey(
      rootId: entry.rootId,
      relativePath: entry.relativePath,
      maxPx: maxPx,
    );
    final cached = await disk.getBytes(cacheKey);
    if (cached != null && cached.isNotEmpty) return cached;

    Uint8List? bytes;
    try {
      if (isSelf) {
        if (entry.rootId == 'library' ||
            (entry.contentUri != null && entry.contentUri!.isNotEmpty)) {
          final lib = serviceLocator.mediaLibraryService();
          final asset = await lib.findByRelativePath(entry.relativePath);
          if (asset != null) {
            bytes = await lib.thumbnailFor(asset, maxPx: maxPx);
          }
        }
        if (bytes == null) {
          final path = entry.absolutePath;
          if (path != null && path.isNotEmpty) {
            final file = File(path);
            if (await file.exists()) {
              bytes = await serviceLocator
                  .thumbnailService()
                  .thumbnailFor(file, maxPx: maxPx);
            }
          }
        }
      } else {
        final fp = peerFingerprint;
        if (fp == null || fp.isEmpty) return null;
        final raw = await serviceLocator.peerApiClient().downloadBytes(
              fp,
              ThumbnailHandler.path,
              query: {
                'rootId': entry.rootId,
                'name': entry.relativePath,
                'max': '$maxPx',
              },
            );
        if (raw != null && raw.isNotEmpty) {
          bytes = Uint8List.fromList(raw);
        }
      }
    } catch (_) {
      return null;
    }
    if (bytes != null && bytes.isNotEmpty) {
      await disk.putBytes(cacheKey, bytes);
    }
    return bytes;
  }

  Future<void> prefetchNeighbors({
    required List<FileEntry> mediaFiles,
    required int centerIndex,
    required bool isSelf,
    String? peerFingerprint,
    int radius = 2,
  }) async {
    if (mediaFiles.isEmpty) return;
    final start = (centerIndex - radius).clamp(0, mediaFiles.length - 1);
    final end = (centerIndex + radius).clamp(0, mediaFiles.length - 1);
    final futures = <Future<void>>[];
    for (var i = start; i <= end; i++) {
      final e = mediaFiles[i];
      if (!e.isImage) continue;
      futures.add(
        loadPreview(
          entry: e,
          isSelf: isSelf,
          peerFingerprint: peerFingerprint,
        ),
      );
    }
    await Future.wait(futures);
  }
}
