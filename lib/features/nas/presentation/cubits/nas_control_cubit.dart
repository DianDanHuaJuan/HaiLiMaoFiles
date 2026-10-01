import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../application/nas_service_switch.dart';
import '../../application/start_nas_service_use_case.dart';
import '../../application/stop_nas_service_use_case.dart';

class NasControlState {
  const NasControlState({
    required this.enabled,
    required this.needsFirstConfirm,
  });

  final bool enabled;
  final bool needsFirstConfirm;

  NasControlState copyWith({
    bool? enabled,
    bool? needsFirstConfirm,
  }) =>
      NasControlState(
        enabled: enabled ?? this.enabled,
        needsFirstConfirm: needsFirstConfirm ?? this.needsFirstConfirm,
      );
}

/// 概览本机卡 NAS 开关（经 DI 状态流，决策 #15）。
class NasControlCubit extends Cubit<NasControlState> {
  NasControlCubit({
    required NasServiceSwitch serviceSwitch,
    required StartNasServiceUseCase start,
    required StopNasServiceUseCase stop,
  })  : _switch = serviceSwitch,
        _start = start,
        _stop = stop,
        super(
          NasControlState(
            enabled: serviceSwitch.isEnabled,
            needsFirstConfirm: serviceSwitch.needsFirstEnableConfirm,
          ),
        ) {
    _sub = _switch.stream.listen((enabled) {
      emit(
        state.copyWith(
          enabled: enabled,
          needsFirstConfirm: _switch.needsFirstEnableConfirm,
        ),
      );
    });
  }

  final NasServiceSwitch _switch;
  final StartNasServiceUseCase _start;
  final StopNasServiceUseCase _stop;
  late final StreamSubscription<bool> _sub;

  /// 用户确认首次开启文案后调用。
  Future<void> ackFirstConfirm() async {
    await _switch.ackFirstEnableConfirm();
    emit(state.copyWith(needsFirstConfirm: false));
  }

  Future<void> setEnabled(bool enabled) async {
    if (enabled) {
      await _start();
    } else {
      await _stop();
    }
  }

  @override
  Future<void> close() async {
    await _sub.cancel();
    return super.close();
  }
}
