import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 本机挂载存储卷（内置 / SD / OTG）。
class StorageVolumeInfo {
  const StorageVolumeInfo({
    required this.path,
    required this.description,
    required this.isPrimary,
    required this.isRemovable,
    required this.writable,
    this.state = '',
  });

  final String path;
  final String description;
  final bool isPrimary;
  final bool isRemovable;
  final bool writable;
  final String state;

  bool get isExternal => isRemovable && !isPrimary;

  factory StorageVolumeInfo.fromMap(Map<dynamic, dynamic> map) {
    return StorageVolumeInfo(
      path: (map['path'] as String?) ?? '',
      description: (map['description'] as String?) ?? '',
      isPrimary: map['isPrimary'] == true,
      isRemovable: map['isRemovable'] == true,
      writable: map['writable'] != false,
      state: (map['state'] as String?) ?? '',
    );
  }
}

/// Android [StorageManager] 卷列表；非 Android 返回空。
class StorageVolumes {
  StorageVolumes({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('com.diubangwenjian/storage_volumes');

  final MethodChannel _channel;

  Future<List<StorageVolumeInfo>> list() async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('listVolumes');
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((e) => StorageVolumeInfo.fromMap(e))
          .where((v) => v.path.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }
}
