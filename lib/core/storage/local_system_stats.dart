import 'package:flutter/services.dart';

/// 本机内存 / 存储快照（概览环形图）。
class LocalSystemStats {
  const LocalSystemStats({
    required this.memTotalBytes,
    required this.memAvailBytes,
    required this.storageTotalBytes,
    required this.storageAvailBytes,
  });

  final int memTotalBytes;
  final int memAvailBytes;
  final int storageTotalBytes;
  final int storageAvailBytes;

  int get memUsedBytes =>
      (memTotalBytes - memAvailBytes).clamp(0, memTotalBytes);

  int get storageUsedBytes =>
      (storageTotalBytes - storageAvailBytes).clamp(0, storageTotalBytes);

  double get memUsedRatio =>
      memTotalBytes > 0 ? memUsedBytes / memTotalBytes : 0;

  double get storageUsedRatio =>
      storageTotalBytes > 0 ? storageUsedBytes / storageTotalBytes : 0;

  static const empty = LocalSystemStats(
    memTotalBytes: 0,
    memAvailBytes: 0,
    storageTotalBytes: 0,
    storageAvailBytes: 0,
  );
}

/// Android MethodChannel 采集；失败返回 [LocalSystemStats.empty]。
class LocalSystemStatsSource {
  static const _channel = MethodChannel('com.diubangwenjian/system_stats');

  Future<LocalSystemStats> read() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('getStats');
      if (raw == null) return LocalSystemStats.empty;
      int asInt(Object? v) {
        if (v is int) return v;
        if (v is num) return v.toInt();
        return 0;
      }

      return LocalSystemStats(
        memTotalBytes: asInt(raw['memTotal']),
        memAvailBytes: asInt(raw['memAvail']),
        storageTotalBytes: asInt(raw['storageTotal']),
        storageAvailBytes: asInt(raw['storageAvail']),
      );
    } catch (_) {
      return LocalSystemStats.empty;
    }
  }
}
