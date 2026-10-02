import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import '../../app/di/service_locator.dart';
import '../../features/nas/data/api/handlers/media_and_mgmt_handlers.dart';
import 'file_entry.dart';

/// 本机 / 对端文件缩略图（内存 LRU）。
class FileThumbnailLoader {
  FileThumbnailLoader._();

  static final FileThumbnailLoader instance = FileThumbnailLoader._();

  static const _maxEntries = 128;
  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();
  final Map<String, Future<Uint8List?>> _inflight = {};

  Future<Uint8List?> load({
    required FileEntry entry,
    required bool isSelf,
    String? peerFingerprint,
    int maxPx = 192,
  }) {
    if (entry.isDirectory || (!entry.isImage && !entry.isVideo)) {
      return Future.value(null);
    }
    final key =
        '${isSelf ? 'local' : peerFingerprint}|${entry.rootId}|${entry.relativePath}|$maxPx';
    final cached = _cache[key];
    if (cached != null) {
      _cache.remove(key);
      _cache[key] = cached;
      return Future.value(cached);
    }
    final pending = _inflight[key];
    if (pending != null) return pending;

    final future = _fetch(
      entry: entry,
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      maxPx: maxPx,
    ).then((bytes) {
      _inflight.remove(key);
      if (bytes != null && bytes.isNotEmpty) {
        _cache[key] = bytes;
        while (_cache.length > _maxEntries) {
          _cache.remove(_cache.keys.first);
        }
      }
      return bytes;
    });
    _inflight[key] = future;
    return future;
  }

  Future<Uint8List?> _fetch({
    required FileEntry entry,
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
