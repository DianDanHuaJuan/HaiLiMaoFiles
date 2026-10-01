import 'local_system_stats.dart';

/// 系统信息采集（doc/02 system_info_service；实现复用 LocalSystemStatsSource）。
class SystemInfoService {
  SystemInfoService({LocalSystemStatsSource? source})
      : _source = source ?? LocalSystemStatsSource();

  final LocalSystemStatsSource _source;

  Future<LocalSystemStats> read() => _source.read();
}
