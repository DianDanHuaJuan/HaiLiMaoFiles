import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../common/app_logger.dart';

/// 本机挂载存储卷（内置 / SD / OTG）。
class StorageVolumeInfo {
  const StorageVolumeInfo({
    required this.path,
    required this.description,
    required this.isPrimary,
    required this.isRemovable,
    required this.writable,
    this.state = '',
    this.rootId = '',
  });

  final String path;
  final String description;
  final bool isPrimary;
  final bool isRemovable;
  final bool writable;
  final String state;

  /// 服务端下发的浏览 rootId（如 `extvol:C:/`）；空则客户端自行拼接。
  final String rootId;

  bool get isExternal => isRemovable && !isPrimary;

  factory StorageVolumeInfo.fromMap(Map<dynamic, dynamic> map) {
    return StorageVolumeInfo(
      path: (map['path'] as String?) ?? '',
      description: (map['description'] as String?) ?? '',
      isPrimary: map['isPrimary'] == true,
      isRemovable: map['isRemovable'] == true,
      writable: map['writable'] != false,
      state: (map['state'] as String?) ?? '',
      rootId: (map['rootId'] as String?) ?? '',
    );
  }
}

/// Android [StorageManager] 卷列表；非 Android 返回空。
///
/// **进程级**短 TTL 缓存 + 单飞，避免目录浏览每次 `/files` / `/storage/volumes`
/// 都打 MethodChannel；通道失败时优先返回上一份成功缓存。
class StorageVolumes {
  StorageVolumes({
    MethodChannel? channel,
    this.cacheTtl = defaultCacheTtl,
  }) : _channel =
            channel ?? const MethodChannel('com.diubangwenjian/storage_volumes');

  static const defaultCacheTtl = Duration(seconds: 8);

  final MethodChannel _channel;
  final Duration cacheTtl;

  static List<StorageVolumeInfo>? _sharedCached;
  static DateTime? _sharedCachedAt;
  static Future<List<StorageVolumeInfo>>? _sharedInflight;

  Future<List<StorageVolumeInfo>> list({bool force = false}) async {
    if (kIsWeb || !Platform.isAndroid) return const [];

    if (!force &&
        _sharedCached != null &&
        _sharedCachedAt != null &&
        DateTime.now().difference(_sharedCachedAt!) < cacheTtl) {
      return _sharedCached!;
    }

    final existing = _sharedInflight;
    if (existing != null) return existing;

    final future = () async {
      try {
        final list = await _fetchFromChannel();
        _sharedCached = List<StorageVolumeInfo>.unmodifiable(list);
        _sharedCachedAt = DateTime.now();
        return _sharedCached!;
      } catch (e, st) {
        AppLogger.log(
          'StorageVolumes.list failed',
          scope: 'extvol',
          error: e,
          stackTrace: st,
        );
        // 通道抖动：沿用缓存，避免把「枚举失败」当成「没有卷」。
        if (_sharedCached != null) return _sharedCached!;
        return const <StorageVolumeInfo>[];
      } finally {
        _sharedInflight = null;
      }
    }();
    _sharedInflight = future;
    return future;
  }

  Future<List<StorageVolumeInfo>> _fetchFromChannel() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listVolumes');
    if (raw == null) {
      throw StateError('listVolumes returned null');
    }
    final list = raw
        .whereType<Map>()
        .map((e) => StorageVolumeInfo.fromMap(e))
        .where((v) => v.path.isNotEmpty)
        .toList(growable: false);
    AppLogger.log(
      'StorageVolumes.list',
      scope: 'extvol',
      details: {
        'count': list.length,
        'items': [
          for (final v in list)
            {
              'path': v.path,
              'primary': v.isPrimary,
              'removable': v.isRemovable,
              'writable': v.writable,
              'state': v.state,
            },
        ],
      },
    );
    return list;
  }

  /// 插拔存储或用户主动刷新时调用。
  static void invalidateShared() {
    _sharedCached = null;
    _sharedCachedAt = null;
  }

  void invalidate() => invalidateShared();
}
