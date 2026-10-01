import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../device/permission_service.dart';

/// MediaStore 图库条目（扁平 /library）。
class MediaLibraryAsset {
  const MediaLibraryAsset({
    required this.id,
    required this.contentUri,
    required this.displayName,
    required this.sizeBytes,
    required this.modifiedAtMs,
    required this.isVideo,
    this.absolutePath,
    this.mimeType = '',
    this.bucketDisplayName = '',
  });

  final String id;
  final String contentUri;
  final String displayName;
  final int sizeBytes;
  final int modifiedAtMs;
  final bool isVideo;
  final String? absolutePath;
  final String mimeType;
  final String bucketDisplayName;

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
      isVideo: type == 'video',
      absolutePath: (map['absolutePath'] as String?)?.trim(),
      mimeType: map['mimeType'] as String? ?? '',
      bucketDisplayName: map['bucketDisplayName'] as String? ?? '',
    );
  }
}

/// 本机 MediaStore 扁平库（对应原 NAS `/library`）。
class MediaLibraryService {
  MediaLibraryService({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('com.diubangwenjian/mediastore');

  static const rootId = 'library';
  static const rootDisplayName = '原机目录';

  final MethodChannel _channel;

  List<MediaLibraryAsset>? _cache;
  DateTime? _cacheAt;
  static const _ttl = Duration(seconds: 30);

  Future<List<MediaLibraryAsset>> listAll({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cache != null &&
        _cacheAt != null &&
        DateTime.now().difference(_cacheAt!) < _ttl) {
      return _cache!;
    }
    if (kIsWeb || (!Platform.isAndroid)) {
      _cache = const [];
      _cacheAt = DateTime.now();
      return _cache!;
    }
    try {
      // 服务端对端浏览也需要本机已授权相册；失败则返回空列表。
      await PermissionService().requestPhotosPermission();
      await PermissionService().requestVideosPermission();
      final images = await _query('queryImages');
      final videos = await _query('queryVideos');
      final merged = [...images, ...videos]
        ..sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
      _cache = merged;
      _cacheAt = DateTime.now();
      return merged;
    } catch (_) {
      _cache = const [];
      _cacheAt = DateTime.now();
      return _cache!;
    }
  }

  Future<MediaLibraryAsset?> findByRelativePath(String relativePath) async {
    final all = await listAll();
    for (final a in all) {
      if (a.relativePath == relativePath || a.displayName == relativePath) {
        return a;
      }
    }
    return null;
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
    try {
      final raw = await _channel.invokeMethod<List<int>>(
        'loadThumbnailFromUri',
        {'uri': asset.contentUri, 'maxPx': maxPx},
      );
      if (raw == null || raw.isEmpty) return null;
      return Uint8List.fromList(raw);
    } catch (_) {
      return null;
    }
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
