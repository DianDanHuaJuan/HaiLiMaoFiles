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
    this.isEmulated = false,
    this.state = '',
    this.rootId = '',
  });

  final String path;
  final String description;

  /// 是否为权威主卷（由原生按 [StorageManager.getPrimaryStorageVolume] 纠正后上报）。
  final bool isPrimary;
  final bool isRemovable;
  final bool isEmulated;
  final bool writable;
  final String state;

  /// 服务端下发的浏览 rootId（如 `extvol:C:/`）；空则客户端自行拼接。
  final String rootId;

  /// 可移动外置（兼容旧语义）；完整判定见 [StorageVolumeClassifier]。
  bool get isExternal => isRemovable && !isPrimary;

  factory StorageVolumeInfo.fromMap(Map<dynamic, dynamic> map) {
    return StorageVolumeInfo(
      path: (map['path'] as String?) ?? '',
      description: (map['description'] as String?) ?? '',
      isPrimary: map['isPrimary'] == true,
      isRemovable: map['isRemovable'] == true,
      isEmulated: map['isEmulated'] == true,
      writable: map['writable'] != false,
      state: (map['state'] as String?) ?? '',
      rootId: (map['rootId'] as String?) ?? '',
    );
  }
}

/// 主卷 / 外置卷分类（防御 OEM 把 USB 误标为 primary）。
abstract final class StorageVolumeClassifier {
  /// 权威系统共享存储（目录树「系统存储」）。
  ///
  /// 优先：`isPrimary` 且像内置卷；再回退 emulated 路径；最后才用裸 `isPrimary`
  ///（避免 OEM 把 USB 也标 primary 且排在列表前面时选错）。
  static StorageVolumeInfo? canonicalPrimary(Iterable<StorageVolumeInfo> all) {
    final list = all.toList(growable: false);
    for (final v in list) {
      if (!v.isPrimary) continue;
      if (_isEmulatedSharedPath(v.path) || v.isEmulated || !v.isRemovable) {
        return v;
      }
    }
    for (final v in list) {
      if (_isEmulatedSharedPath(v.path)) return v;
    }
    for (final v in list) {
      if (v.isPrimary && !v.isRemovable) return v;
    }
    for (final v in list) {
      if (v.isPrimary) return v;
    }
    return null;
  }

  /// OTG / SD 等可浏览外置（非权威主卷）。
  static List<StorageVolumeInfo> secondaryExternals(
    Iterable<StorageVolumeInfo> all,
  ) {
    final primary = canonicalPrimary(all);
    final primaryPath = primary == null ? null : _norm(primary.path);
    return [
      for (final v in all)
        if (_isSecondaryExternal(v, primaryPath)) v,
    ];
  }

  static bool _isSecondaryExternal(
    StorageVolumeInfo v,
    String? primaryPath,
  ) {
    final path = _norm(v.path);
    if (path.isEmpty) return false;
    if (primaryPath != null && path == primaryPath) return false;
    if (_isEmulatedSharedPath(path)) return false;

    // 路径已排除权威主卷后：可移除 / 非模拟 / UUID 挂载点 / 仍被标成非 primary
    return v.isRemovable ||
        !v.isEmulated ||
        _looksLikeUuidStoragePath(path) ||
        !v.isPrimary;
  }

  static bool _isEmulatedSharedPath(String path) {
    final n = _norm(path);
    return n == '/storage/emulated/0' || n.startsWith('/storage/emulated/0/');
  }

  /// `/storage/XXXX-XXXX` 或 `/storage/<长十六进制>`（USB/SD 常见）。
  static bool _looksLikeUuidStoragePath(String path) {
    final n = _norm(path);
    final m = RegExp(r'^/storage/([^/]+)$').firstMatch(n);
    if (m == null) return false;
    final id = m.group(1)!;
    if (id == 'emulated' || id == 'self') return false;
    return RegExp(r'^[0-9A-Fa-f]{4,}(-[0-9A-Fa-f]+)*$').hasMatch(id) ||
        RegExp(r'^[0-9A-Fa-f]{8,}$').hasMatch(id);
  }

  static String _norm(String path) =>
      path.trim().replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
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
            channel ?? const MethodChannel('com.hailimaofiles/storage_volumes');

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
              'emulated': v.isEmulated,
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
