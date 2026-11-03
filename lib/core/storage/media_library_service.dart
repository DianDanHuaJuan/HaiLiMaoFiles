import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../debug/thumb_diag_log.dart';
import '../file_provider/file_entry.dart';

/// MediaStore 图库条目（扁平 /library）。
class MediaLibraryAsset {
  const MediaLibraryAsset({
    required this.id,
    required this.contentUri,
    required this.displayName,
    required this.sizeBytes,
    required this.modifiedAtMs,
    required this.mediaKind,
    this.absolutePath,
    this.mimeType = '',
    this.bucketDisplayName = '',
  });

  final String id;
  final String contentUri;
  final String displayName;
  final int sizeBytes;
  final int modifiedAtMs;
  final String mediaKind; // image | video | audio
  final String? absolutePath;
  final String mimeType;
  final String bucketDisplayName;

  bool get isVideo => mediaKind == 'video';
  bool get isImage => mediaKind == 'image';
  bool get isAudio => mediaKind == 'audio';

  /// 对外相对路径：用稳定 id，避免重名覆盖。
  String get relativePath => id;

  factory MediaLibraryAsset.fromMap(Map<String, dynamic> map) {
    final type = (map['mediaType'] as String? ?? '').toLowerCase();
    return MediaLibraryAsset(
      id: map['id']?.toString() ?? '',
      contentUri: map['contentUri'] as String? ?? '',
      displayName: map['displayName'] as String? ?? '',
      sizeBytes: (map['size'] as num?)?.toInt() ?? 0,
      modifiedAtMs: (map['dateModified'] as num?)?.toInt() ?? 0,
      mediaKind: type.isEmpty ? 'image' : type,
      absolutePath: (map['absolutePath'] as String?)?.trim(),
      mimeType: map['mimeType'] as String? ?? '',
      bucketDisplayName: map['bucketDisplayName'] as String? ?? '',
    );
  }

  FileEntry toFileEntry() => FileEntry(
        name: displayName.isEmpty ? id : displayName,
        relativePath: relativePath,
        rootId: MediaLibraryService.rootId,
        rootDisplayName: MediaLibraryService.rootDisplayName,
        isDirectory: false,
        sizeBytes: sizeBytes,
        modifiedAtMs: modifiedAtMs,
        absolutePath: absolutePath,
        contentUri: contentUri,
        mediaKind: mediaKind,
      );
}

/// MediaStore 列表分页结果。
class MediaLibraryPage {
  const MediaLibraryPage({
    required this.items,
    required this.total,
    required this.offset,
    required this.limit,
    required this.hasMore,
  });

  final List<MediaLibraryAsset> items;
  final int total;
  final int offset;
  final int limit;
  final bool hasMore;
}

/// 本机 MediaStore 扁平库（对应 NAS `rootId=library`）。
class MediaLibraryService {
  MediaLibraryService({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('com.diubangwenjian/mediastore');

  static const rootId = 'library';
  static const rootDisplayName = '系统存储';

  final MethodChannel _channel;

  List<MediaLibraryAsset>? _cache;
  Map<String, MediaLibraryAsset>? _byRelativePath;
  DateTime? _cacheAt;
  static const _ttl = Duration(seconds: 30);

  void invalidateCache() {
    _cache = null;
    _byRelativePath = null;
    _cacheAt = null;
  }

  void _setCache(List<MediaLibraryAsset> list) {
    _cache = list;
    _cacheAt = DateTime.now();
    final map = <String, MediaLibraryAsset>{};
    for (final a in list) {
      map[a.relativePath] = a;
      if (a.displayName.isNotEmpty) map.putIfAbsent(a.displayName, () => a);
      if (a.id.isNotEmpty) map.putIfAbsent(a.id, () => a);
    }
    _byRelativePath = map;
  }

  Future<List<MediaLibraryAsset>> listAll({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cache != null &&
        _cacheAt != null &&
        DateTime.now().difference(_cacheAt!) < _ttl) {
      return _cache!;
    }
    if (kIsWeb || (!Platform.isAndroid)) {
      _setCache(const []);
      return _cache!;
    }
    try {
      // 禁止在此处 Permission.request()：NAS HTTP 线程无 Activity，弹窗会挂死请求，
      // 对端表现为「不可达或未开启 NAS」。权限应在开启 NAS 时已申请。
      final images = await _query('queryImages');
      final videos = await _query('queryVideos');
      final audio = await _query('queryAudio');
      // 双保险：原生已跳过 SIZE<=0，此处再滤一层。
      final merged = [
        for (final a in [...images, ...videos, ...audio])
          if (a.sizeBytes > 0) a,
      ]..sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
      _setCache(merged);
      return merged;
    } catch (_) {
      _setCache(const []);
      return _cache!;
    }
  }

  /// [path] 可选过滤：`image` / `video` / `audio`；空=全部。
  Future<List<MediaLibraryAsset>> listFiltered({
    String path = '',
    bool forceRefresh = false,
  }) async {
    final all = await listAll(forceRefresh: forceRefresh);
    final filter = path.trim().toLowerCase();
    if (filter.isEmpty) return all;
    return all.where((a) => a.mediaKind == filter).toList(growable: false);
  }

  /// 分页切片（内存缓存上的 offset/limit；对齐 NASClient pageSize≈120）。
  Future<MediaLibraryPage> listPage({
    String path = '',
    int offset = 0,
    int limit = 120,
    bool forceRefresh = false,
  }) async {
    final all = await listFiltered(path: path, forceRefresh: forceRefresh);
    final total = all.length;
    final start = offset.clamp(0, total);
    final end = (start + limit.clamp(1, 500)).clamp(0, total);
    return MediaLibraryPage(
      items: all.sublist(start, end),
      total: total,
      offset: start,
      limit: limit,
      hasMore: end < total,
    );
  }

  Future<MediaLibraryAsset?> findByRelativePath(String relativePath) async {
    await listAll();
    return _byRelativePath?[relativePath];
  }

  Future<Uint8List?> readBytes(
    MediaLibraryAsset asset, {
    int? rangeStart,
    int? rangeEnd,
  }) async {
    final path = asset.absolutePath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) {
        if (rangeStart != null && rangeEnd != null) {
          final raf = await file.open();
          try {
            await raf.setPosition(rangeStart);
            final len = (rangeEnd - rangeStart + 1).clamp(0, 1 << 30);
            return await raf.read(len);
          } finally {
            await raf.close();
          }
        }
        return await file.readAsBytes();
      }
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'readMediaFile',
        {
          'uri': asset.contentUri,
          if (rangeStart != null) 'rangeStart': rangeStart,
          if (rangeEnd != null) 'rangeEnd': rangeEnd,
        },
      );
      if (raw == null) return null;
      final bytes = raw['bytes'];
      if (bytes is List) {
        return Uint8List.fromList(List<int>.from(bytes));
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> thumbnailFor(
    MediaLibraryAsset asset, {
    int maxPx = 256,
  }) async {
    if (asset.isAudio) return null;
    final sw = Stopwatch()..start();
    try {
      final path = asset.absolutePath?.trim();
      final raw = await _channel.invokeMethod<List<int>>(
        'loadThumbnailFromUri',
        {
          'uri': asset.contentUri,
          'maxPx': maxPx,
          if (path != null && path.isNotEmpty) 'path': path,
        },
      );
      if (raw == null || raw.isEmpty) {
        if (ThumbDiagLog.enabled) {
          ThumbDiagLog.log('MLS_URI_EMPTY', {
            'name': asset.displayName,
            'uri': asset.contentUri,
            'path': asset.absolutePath,
            'maxPx': maxPx,
            'ms': sw.elapsedMilliseconds,
          });
        }
        return null;
      }
      if (ThumbDiagLog.enabled) {
        ThumbDiagLog.log('MLS_URI_OK', {
          'name': asset.displayName,
          'bytes': raw.length,
          'ms': sw.elapsedMilliseconds,
        });
      }
      return Uint8List.fromList(raw);
    } catch (e) {
      if (ThumbDiagLog.enabled) {
        ThumbDiagLog.log('MLS_URI_FAIL', {
          'name': asset.displayName,
          'uri': asset.contentUri,
          'path': asset.absolutePath,
          'error': '$e',
          'ms': sw.elapsedMilliseconds,
        });
      }
      return null;
    }
  }

  Future<bool> deleteAsset(MediaLibraryAsset asset) async {
    try {
      final ok = await _channel.invokeMethod<bool>('deleteMedia', {
        'uri': asset.contentUri,
        if (asset.absolutePath != null && asset.absolutePath!.isNotEmpty)
          'path': asset.absolutePath,
      });
      if (ok == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteByRelativePath(String relativePath) async {
    final asset = await findByRelativePath(relativePath);
    if (asset == null) return false;
    return deleteAsset(asset);
  }

  /// 落临时文件供流式 HTTP / 本机播放。
  Future<File?> materializeTemp(MediaLibraryAsset asset, Directory tempDir) async {
    final path = asset.absolutePath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) return file;
    }
    final bytes = await readBytes(asset);
    if (bytes == null || bytes.isEmpty) return null;
    final dest = File(
      '${tempDir.path}${Platform.pathSeparator}lib_${asset.id}_${asset.displayName}',
    );
    await dest.writeAsBytes(bytes, flush: true);
    return dest;
  }

  Future<List<MediaLibraryAsset>> _query(String method) async {
    final raw = await _channel.invokeListMethod<Object?>(method);
    if (raw == null) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          MediaLibraryAsset.fromMap(Map<String, dynamic>.from(item)),
    ];
  }
}
