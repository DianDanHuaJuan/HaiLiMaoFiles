import 'nas_service_switch.dart';

/// 开启 NAS：写开关 → 触发 announce/前台联动（由 [NasServiceSwitch.onChanged]）。
class StartNasServiceUseCase {
  StartNasServiceUseCase({required NasServiceSwitch serviceSwitch})
      : _switch = serviceSwitch;

  final NasServiceSwitch _switch;

  Future<void> call() => _switch.setEnabled(true);
}
