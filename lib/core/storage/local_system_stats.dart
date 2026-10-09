import 'package:flutter/services.dart';

import 'external_volume_browser.dart';
import 'storage_volumes.dart';

/// 本机内存 / 存储快照（概览环形图）。
class LocalSystemStats {
  const LocalSystemStats({
    required this.memTotalBytes,
    required this.memAvailBytes,
    required this.storageTotalBytes,
    required this.storageAvailBytes,
    this.externalTotalBytes = 0,
    this.externalAvailBytes = 0,
    this.externalLabel = '',
    this.batteryPercent = 0,
    this.isCharging = false,
  });

  final int memTotalBytes;
  final int memAvailBytes;
  final int storageTotalBytes;
  final int storageAvailBytes;

  /// 外置卷（OTG/SD）总容量；无外置为 0。
  final int externalTotalBytes;

  /// 外置卷可用容量。
  final int externalAvailBytes;

  /// 外置卷显示名（系统 description）。
  final String externalLabel;

  /// 电量 0–100。
  final int batteryPercent;

  final bool isCharging;

  bool get hasExternal => externalTotalBytes > 0;

  int get memUsedBytes =>
      (memTotalBytes - memAvailBytes).clamp(0, memTotalBytes);

  int get storageUsedBytes =>
      (storageTotalBytes - storageAvailBytes).clamp(0, storageTotalBytes);

  int get externalUsedBytes =>
      (externalTotalBytes - externalAvailBytes).clamp(0, externalTotalBytes);

  double get memUsedRatio =>
      memTotalBytes > 0 ? memUsedBytes / memTotalBytes : 0;

  double get storageUsedRatio =>
      storageTotalBytes > 0 ? storageUsedBytes / storageTotalBytes : 0;

  double get externalUsedRatio =>
      externalTotalBytes > 0 ? externalUsedBytes / externalTotalBytes : 0;

  static const empty = LocalSystemStats(
    memTotalBytes: 0,
    memAvailBytes: 0,
    storageTotalBytes: 0,
    storageAvailBytes: 0,
    batteryPercent: 0,
    isCharging: false,
  );
}

/// Android MethodChannel 采集；失败返回 [LocalSystemStats.empty]。
class LocalSystemStatsSource {
  LocalSystemStatsSource({
    MethodChannel? statsChannel,
    StorageVolumes? volumes,
  })  : _channel =
            statsChannel ?? const MethodChannel('com.diubangwenjian/system_stats'),
        _volumes = volumes ?? StorageVolumes();

  final MethodChannel _channel;
  final StorageVolumes _volumes;

  Future<LocalSystemStats> read() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('getStats');
      if (raw == null) return LocalSystemStats.empty;

      final external = await _readPreferredExternal();

      return LocalSystemStats(
        memTotalBytes: _asInt(raw['memTotal']),
        memAvailBytes: _asInt(raw['memAvail']),
        storageTotalBytes: _asInt(raw['storageTotal']),
        storageAvailBytes: _asInt(raw['storageAvail']),
        externalTotalBytes: external.$1,
        externalAvailBytes: external.$2,
        externalLabel: external.$3,
        batteryPercent: _asInt(raw['batteryPercent']).clamp(0, 100),
        isCharging: raw['isCharging'] == true,
      );
    } catch (_) {
      return LocalSystemStats.empty;
    }
  }

  /// 优先可写非主卷，否则任意已挂载非主卷。返回 (total, avail, label)。
  Future<(int, int, String)> _readPreferredExternal() async {
    try {
      final browser = ExternalVolumeBrowser(volumes: _volumes);
      final list = await browser.listExternalVolumes();
      if (list.isEmpty) return (0, 0, '');

      StorageVolumeInfo? pick;
      for (final v in list) {
        if (v.writable) {
          pick = v;
          break;
        }
      }
      pick ??= list.first;

      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getPathStats',
        <String, dynamic>{'path': pick.path},
      );
      if (raw == null) return (0, 0, '');
      final total = _asInt(raw['total']);
      final avail = _asInt(raw['avail']);
      if (total <= 0) return (0, 0, '');
      final label =
          pick.description.trim().isEmpty ? '外置' : pick.description.trim();
      return (total, avail, label);
    } catch (_) {
      return (0, 0, '');
    }
  }

  static int _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return 0;
  }
}
