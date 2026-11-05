import '../../../core/nas/nas_keep_alive.dart';
import 'nas_service_switch.dart';

/// 开启 NAS：持久化开关 → 将宿主/发现装入 FGS 运行时。
class StartNasServiceUseCase {
  StartNasServiceUseCase({
    required NasServiceSwitch serviceSwitch,
    Future<void> Function()? ensureHostRunning,
  })  : _switch = serviceSwitch,
        // 兼容旧 DI；宿主改由 NasKeepAlive / FGS 接管。
        _ensureHostRunning = ensureHostRunning;

  final NasServiceSwitch _switch;
  // ignore: unused_field
  final Future<void> Function()? _ensureHostRunning;

  Future<void> call() async {
    await _switch.setEnabled(true);
    await NasKeepAlive.sync(true);
  }
}
