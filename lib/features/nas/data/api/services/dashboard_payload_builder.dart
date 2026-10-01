import '../../../../../core/storage/local_system_stats.dart';
import '../../../../../core/storage/storage_constants.dart';
import '../../../../../core/storage/storage_root_store.dart';

/// dashboard JSON 组装 + 短缓存。
class DashboardPayloadBuilder {
  DashboardPayloadBuilder({
    required this.readStats,
    required this.rootStore,
    this.cacheTtl = const Duration(seconds: 3),
  });

  final Future<LocalSystemStats> Function() readStats;
  final StorageRootStore rootStore;
  final Duration cacheTtl;

  LocalSystemStats? _cachedStats;
  DateTime? _cachedAt;
  Map<String, dynamic>? _cachedPayload;

  Future<Map<String, dynamic>> build({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _cachedPayload != null &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < cacheTtl) {
      return _cachedPayload!;
    }
    final stats = await readStats();
    _cachedStats = stats;
    final root = await rootStore.ensureCurrent();
    final payload = {
      'memTotalBytes': stats.memTotalBytes,
      'memAvailBytes': stats.memAvailBytes,
      'storageTotalBytes': stats.storageTotalBytes,
      'storageAvailBytes': stats.storageAvailBytes,
      'shareRoot': {
        'id': root.id,
        'displayName': root.displayName,
        'kind': root.kind.name,
        'revoked': root.revoked,
      },
      'defaultShareLabel': StorageConstants.displayPathLabel,
      'generatedAtMs': now.millisecondsSinceEpoch,
    };
    _cachedAt = now;
    _cachedPayload = payload;
    return payload;
  }

  LocalSystemStats? get lastStats => _cachedStats;
}

/// 系统状态短缓存（概览 / dashboard 共用入口可选）。
class SystemStatusCache {
  SystemStatusCache({required this.builder});

  final DashboardPayloadBuilder builder;

  Future<Map<String, dynamic>> snapshot({bool force = false}) =>
      builder.build(force: force);
}
