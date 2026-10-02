import 'nas_service_switch.dart';

/// 开启 NAS：确保宿主在听 → 写开关 → announce（由 [NasServiceSwitch.onChanged]）。
class StartNasServiceUseCase {
  StartNasServiceUseCase({
    required NasServiceSwitch serviceSwitch,
    Future<void> Function()? ensureHostRunning,
  })  : _switch = serviceSwitch,
        _ensureHostRunning = ensureHostRunning;

  final NasServiceSwitch _switch;
  final Future<void> Function()? _ensureHostRunning;

  Future<void> call() async {
    await _ensureHostRunning?.call();
    await _switch.setEnabled(true);
  }
}
