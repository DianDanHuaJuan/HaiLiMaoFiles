import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/identity/device_identity_service.dart';

class OverviewState {
  const OverviewState({
    required this.identityFuture,
    required this.pairingPasswordFuture,
  });

  final Future<DeviceIdentity> identityFuture;
  final Future<String> pairingPasswordFuture;

  OverviewState copyWith({
    Future<DeviceIdentity>? identityFuture,
    Future<String>? pairingPasswordFuture,
  }) =>
      OverviewState(
        identityFuture: identityFuture ?? this.identityFuture,
        pairingPasswordFuture:
            pairingPasswordFuture ?? this.pairingPasswordFuture,
      );
}

/// 概览页身份 / 配对密码编排（doc/01 §七 期 D）。
class OverviewCubit extends Cubit<OverviewState> {
  OverviewCubit() : super(_initial());

  static OverviewState _initial() => OverviewState(
        identityFuture: serviceLocator.deviceIdentityService.identity,
        pairingPasswordFuture: serviceLocator.pairingHostService().then(
              (h) => h.pairingPassword(),
            ),
      );

  void reloadFutures() {
    emit(_initial());
  }

  Future<void> refresh() async {
    reloadFutures();
    await Future.wait([
      state.identityFuture,
      state.pairingPasswordFuture,
      serviceLocator.localBasics.refresh(),
    ]);
  }

  Future<void> renameDevice(String newName) async {
    await serviceLocator.deviceIdentityService.rename(newName);
    reloadFutures();
  }
}
