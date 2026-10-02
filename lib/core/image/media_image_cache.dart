import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// L2 预览级磁盘缓存（对齐 NASClient TrustedMediaCache：上限 + mtime 淘汰）。
class PreviewDiskCache {
  PreviewDiskCache({this.maxBytes = 400 << 20});

  /// 默认约 400MB。
  final int maxBytes;

  Future<Directory>? _dirFuture;

  Future<Directory> _ensureDir() {
    return _dirFuture ??= () async {
      final tmp = await getTemporaryDirectory();
      final d = Directory(p.join(tmp.path, 'wenjian_preview_cache'));
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }();
  }

  String _fileName(String cacheKey) {
    final digest = cacheKey.hashCode.toUnsigned(32).toRadixString(16);
    final safe = cacheKey.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final clipped = safe.length > 48 ? safe.substring(0, 48) : safe;
    return '${clipped}_$digest.jpg';
  }

  Future<File> _fileFor(String cacheKey) async {
    final dir = await _ensureDir();
    return File(p.join(dir.path, _fileName(cacheKey)));
  }

  Future<File?> getFile(String cacheKey) async {
    try {
      final f = await _fileFor(cacheKey);
      if (await f.exists() && await f.length() > 0) return f;
    } catch (_) {}
    return null;
  }

  Future<Uint8List?> getBytes(String cacheKey) async {
    final f = await getFile(cacheKey);
    if (f == null) return null;
    try {
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<File?> putBytes(String cacheKey, List<int> bytes) async {
    if (bytes.isEmpty) return null;
    try {
      final f = await _fileFor(cacheKey);
      final part = File('${f.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      if (await f.exists()) await f.delete();
      await part.rename(f.path);
      await _evictIfNeeded();
      return f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _evictIfNeeded() async {
    final dir = await _ensureDir();
    final files = <File>[];
    await for (final e in dir.list(followLinks: false)) {
      if (e is File && !e.path.endsWith('.part')) files.add(e);
    }
    var total = 0;
    final stats = <File, FileStat>{};
    for (final f in files) {
      try {
        final st = await f.stat();
        stats[f] = st;
        total += st.size;
      } catch (_) {}
    }
    if (total <= maxBytes) return;
    final ordered = stats.keys.toList()
      ..sort(
        (a, b) => stats[a]!.modified.compareTo(stats[b]!.modified),
      );
    for (final f in ordered) {
      if (total <= maxBytes) break;
      try {
        final size = stats[f]?.size ?? 0;
        await f.delete();
        total -= size;
      } catch (_) {}
    }
  }

  /// 预览缓存键：与网格 LRU 命名空间分离。
  static String previewKey({
    required String rootId,
    required String relativePath,
    int maxPx = 1280,
  }) =>
      'preview|$rootId|$relativePath|$maxPx';
}

/// L0 网格缩略图：视口队列 + 内存 LRU + 有限并发（对齐 NASClient ThumbnailRepository）。
class GridThumbnailCache extends ChangeNotifier {
  GridThumbnailCache._();

  static final GridThumbnailCache instance = GridThumbnailCache._();

  static const maxEntries = 200;
  static const maxConcurrent = 3;
  static const failTtl = Duration(seconds: 60);

  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();
  final Map<String, Future<Uint8List?>> _inflight = {};
  final Map<String, DateTime> _failedUntil = {};
  final List<_ThumbJob> _queue = [];
  var _running = 0;

  Uint8List? getCached(String key) {
    final v = _cache[key];
    if (v == null) return null;
    _cache.remove(key);
    _cache[key] = v;
    return v;
  }

  void put(String key, Uint8List bytes) {
    if (bytes.isEmpty) return;
    _cache.remove(key);
    _cache[key] = bytes;
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _failedUntil.remove(key);
    notifyListeners();
  }

  static String keyFor({
    required bool isSelf,
    String? peerFingerprint,
    required FileEntryKey entry,
    int maxPx = 192,
  }) =>
      '${isSelf ? 'local' : peerFingerprint}|${entry.rootId}|${entry.relativePath}|$maxPx';

  /// 视口驱动：优先 [priority] 段，再补邻接；滚动中可反复调用。
  void requestVisible({
    required List<FileEntryKey> entries,
    required int firstIndex,
    required int lastIndex,
    required bool isSelf,
    String? peerFingerprint,
    required Future<Uint8List?> Function(FileEntryKey entry) fetcher,
    int preload = 8,
    int maxPx = 192,
  }) {
    if (entries.isEmpty) return;
    final start = (firstIndex - preload).clamp(0, entries.length - 1);
    final end = (lastIndex + preload).clamp(0, entries.length - 1);
    final jobs = <_ThumbJob>[];
    for (var i = start; i <= end; i++) {
      final e = entries[i];
      if (!e.isMedia) continue;
      final key = keyFor(
        isSelf: isSelf,
        peerFingerprint: peerFingerprint,
        entry: e,
        maxPx: maxPx,
      );
      if (getCached(key) != null) continue;
      final failAt = _failedUntil[key];
      if (failAt != null && DateTime.now().isBefore(failAt)) continue;
      if (_inflight.containsKey(key)) continue;
      if (_queue.any((j) => j.key == key)) continue;
      jobs.add(
        _ThumbJob(
          key: key,
          entry: e,
          fetcher: fetcher,
          // 可见区优先
          priority: i >= firstIndex && i <= lastIndex ? 0 : 1,
        ),
      );
    }
    jobs.sort((a, b) => a.priority.compareTo(b.priority));
    _queue.addAll(jobs);
    _pump();
  }

  void _pump() {
    while (_running < maxConcurrent && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      if (getCached(job.key) != null) continue;
      if (_inflight.containsKey(job.key)) continue;
      _running++;
      final future = job.fetcher(job.entry).then((bytes) {
        _inflight.remove(job.key);
        _running--;
        if (bytes != null && bytes.isNotEmpty) {
          _cache[job.key] = bytes;
          while (_cache.length > maxEntries) {
            _cache.remove(_cache.keys.first);
          }
          _failedUntil.remove(job.key);
          notifyListeners();
        } else {
          _failedUntil[job.key] = DateTime.now().add(failTtl);
        }
        _pump();
        return bytes;
      }).catchError((_) {
        _inflight.remove(job.key);
        _running--;
        _failedUntil[job.key] = DateTime.now().add(failTtl);
        _pump();
        return null;
      });
      _inflight[job.key] = future;
    }
  }

  void clear() {
    _cache.clear();
    _queue.clear();
    _failedUntil.clear();
    notifyListeners();
  }
}

/// 轻量条目键（避免网格持有过多闭包）。
class FileEntryKey {
  const FileEntryKey({
    required this.rootId,
    required this.relativePath,
    required this.isMedia,
    this.absolutePath,
    this.contentUri,
  });

  final String rootId;
  final String relativePath;
  final bool isMedia;
  final String? absolutePath;
  final String? contentUri;
}

class _ThumbJob {
  _ThumbJob({
    required this.key,
    required this.entry,
    required this.fetcher,
    required this.priority,
  });

  final String key;
  final FileEntryKey entry;
  final Future<Uint8List?> Function(FileEntryKey entry) fetcher;
  final int priority;
}
