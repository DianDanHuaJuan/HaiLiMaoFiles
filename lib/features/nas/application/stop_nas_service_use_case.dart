import 'nas_service_switch.dart';

/// 关闭 NAS：写开关 → 路由守卫立即 503、announce cap 降级。
class StopNasServiceUseCase {
  StopNasServiceUseCase({required NasServiceSwitch serviceSwitch})
      : _switch = serviceSwitch;

  final NasServiceSwitch _switch;

  Future<void> call() => _switch.setEnabled(false);
}
