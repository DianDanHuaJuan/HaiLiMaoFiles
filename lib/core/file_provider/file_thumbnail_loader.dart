import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../app/di/service_locator.dart';
import '../image/media_image_cache.dart';
import '../protocol/nas_api_paths.dart';
import 'file_entry.dart';

/// 网格缩略图门面：视口调度走 [GridThumbnailCache]，单拉复用同一 LRU。
class FileThumbnailLoader {
  FileThumbnailLoader._();

  static final FileThumbnailLoader instance = FileThumbnailLoader._();

  static const _preloadCount = 8;
  static const _peerBatchMax = 5;
  static const _peerBatchDebounce = Duration(milliseconds: 24);

  GridThumbnailCache get cache => GridThumbnailCache.instance;

  Uint8List? peek(FileEntry entry, {required bool isSelf, String? peerFingerprint}) {
    final key = GridThumbnailCache.keyFor(
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      entry: _keyOf(entry),
    );
    return cache.peek(key);
  }

  Stream<void> watch(
    FileEntry entry, {
    required bool isSelf,
    String? peerFingerprint,
  }) {
    final key = GridThumbnailCache.keyFor(
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      entry: _keyOf(entry),
    );
    return cache.updates.where((k) => k == key).map((_) {});
  }

  /// 视口请求：仅切片窗口建 key；[allowPreload]/[scrollBias] 对齐原客户端。
  void requestVisibleRange({
    required List<FileEntry> entries,
    required int firstIndex,
    required int lastIndex,
    required bool isSelf,
    String? peerFingerprint,
    bool allowPreload = true,
    int scrollBias = 0,
  }) {
    if (entries.isEmpty) return;
    final preload = allowPreload ? _preloadCount : 0;
    final start = (firstIndex - preload).clamp(0, entries.length - 1);
    final end = (lastIndex + preload).clamp(0, entries.length - 1);
    if (start > end) return;

    final slice = <FileEntryKey>[];
    for (var i = start; i <= end; i++) {
      slice.add(_keyOf(entries[i]));
    }

    cache.requestVisible(
      entries: slice,
      windowStartIndex: start,
      firstIndex: firstIndex,
      lastIndex: lastIndex,
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      allowPreload: allowPreload,
      scrollBias: scrollBias,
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
    final hit = cache.peek(key);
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
      return _fetchPeerCoalesced(
        fingerprint: fp,
        entry: entry,
        maxPx: maxPx,
      );
    } catch (_) {
      return null;
    }
  }

  // --- 对端 batch 合并（失败 fallback 单张 GET）---

  final Map<String, _PeerWaiter> _peerWaiters = {};
  Timer? _peerBatchTimer;
  String? _peerBatchFp;
  int? _peerBatchMaxPx;

  Future<Uint8List?> _fetchPeerCoalesced({
    required String fingerprint,
    required FileEntryKey entry,
    required int maxPx,
  }) {
    final id = '${entry.rootId}\u0000${entry.relativePath}';
    final existing = _peerWaiters[id];
    if (existing != null) return existing.completer.future;

    final waiter = _PeerWaiter(entry: entry, completer: Completer<Uint8List?>());
    _peerWaiters[id] = waiter;
    _peerBatchFp = fingerprint;
    _peerBatchMaxPx = maxPx;
    _peerBatchTimer?.cancel();
    _peerBatchTimer = Timer(_peerBatchDebounce, _flushPeerBatch);
    return waiter.completer.future;
  }

  Future<void> _flushPeerBatch() async {
    final fp = _peerBatchFp;
    final maxPx = _peerBatchMaxPx ?? 192;
    if (fp == null || _peerWaiters.isEmpty) return;

    final pending = Map<String, _PeerWaiter>.from(_peerWaiters);
    _peerWaiters.clear();
    _peerBatchFp = null;
    _peerBatchMaxPx = null;

    final ids = pending.keys.toList();
    for (var i = 0; i < ids.length; i += _peerBatchMax) {
      final chunkIds = ids.skip(i).take(_peerBatchMax).toList();
      final items = [
        for (final id in chunkIds)
          {
            'rootId': pending[id]!.entry.rootId,
            'name': pending[id]!.entry.relativePath,
          },
      ];
      final ok = await _tryPeerBatch(
        fingerprint: fp,
        maxPx: maxPx,
        items: items,
        waiters: [for (final id in chunkIds) pending[id]!],
      );
      if (!ok) {
        await Future.wait([
          for (final id in chunkIds)
            _completePeerSingle(
              fingerprint: fp,
              maxPx: maxPx,
              waiter: pending[id]!,
            ),
        ]);
      }
    }
  }

  Future<bool> _tryPeerBatch({
    required String fingerprint,
    required int maxPx,
    required List<Map<String, String>> items,
    required List<_PeerWaiter> waiters,
  }) async {
    try {
      final resp = await serviceLocator.peerApiClient().post(
            fingerprint,
            NasApiPaths.thumbnailsBatch,
            body: {'max': maxPx, 'items': items},
          );
      if (resp == null || resp.statusCode != 200) return false;
      final data = resp.data;
      Map<String, dynamic>? map;
      if (data is Map<String, dynamic>) {
        map = data;
      } else if (data is String) {
        map = jsonDecode(data) as Map<String, dynamic>?;
      } else if (data is Map) {
        map = Map<String, dynamic>.from(data);
      }
      if (map == null) return false;
      final outItems = map['items'] as List<dynamic>? ?? const [];
      final byName = <String, Uint8List?>{};
      for (final raw in outItems) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final rootId = m['rootId'] as String? ?? '';
        final name = m['name'] as String? ?? '';
        final ok = m['ok'] == true;
        final b64 = m['jpegBase64'] as String?;
        Uint8List? bytes;
        if (ok && b64 != null && b64.isNotEmpty) {
          bytes = Uint8List.fromList(base64Decode(b64));
        }
        byName['$rootId\u0000$name'] = bytes;
      }
      for (final w in waiters) {
        final key = '${w.entry.rootId}\u0000${w.entry.relativePath}';
        if (!byName.containsKey(key)) {
          // 缺项：该 waiter 走单张
          await _completePeerSingle(
            fingerprint: fingerprint,
            maxPx: maxPx,
            waiter: w,
          );
          continue;
        }
        if (!w.completer.isCompleted) {
          w.completer.complete(byName[key]);
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _completePeerSingle({
    required String fingerprint,
    required int maxPx,
    required _PeerWaiter waiter,
  }) async {
    if (waiter.completer.isCompleted) return;
    try {
      final bytes = await serviceLocator.peerApiClient().downloadBytes(
            fingerprint,
            NasApiPaths.thumbnail,
            query: {
              'rootId': waiter.entry.rootId,
              'name': waiter.entry.relativePath,
              'max': '$maxPx',
            },
          );
      waiter.completer.complete(
        bytes == null || bytes.isEmpty ? null : Uint8List.fromList(bytes),
      );
    } catch (_) {
      waiter.completer.complete(null);
    }
  }
}

class _PeerWaiter {
  _PeerWaiter({required this.entry, required this.completer});

  final FileEntryKey entry;
  final Completer<Uint8List?> completer;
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
              NasApiPaths.thumbnail,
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
