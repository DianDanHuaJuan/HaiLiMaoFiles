import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/pairing/pairing_payload.dart';
import '../../../../core/pairing/pairing_services.dart';
import '../../data/datasources/pairing_remote_data_source.dart';
import '../../data/host_endpoints/pairing_endpoint.dart';

/// 配对弹层一次性状态机①（doc/04 §4.2，决策 #16）。
///
/// idle → pairing（qrShow | scan | password）→ success | failed；
/// 失败可重试回 idle。成功由 UI 层 toast + 关闭弹层（副作用不进状态）。
sealed class PairingFlowState {
  const PairingFlowState();
}

/// 初始：三个引导入口（我的二维码 / 扫一扫 / 输密码）。
class PairingFlowIdle extends PairingFlowState {
  const PairingFlowIdle();
}

/// 二维码展示态（等待被扫；payload 生成完成后进入）。
class PairingFlowQrShow extends PairingFlowState {
  const PairingFlowQrShow(this.payload);

  final PairingPayload payload;
}

/// 执行中（相机取景 / 密码提交 / 载荷生成）。
class PairingFlowRunning extends PairingFlowState {
  const PairingFlowRunning(this.mode);

  final PairingMode mode;
}

enum PairingMode { qrShow, scan, password }

/// 失败（密码错/票据失效/网络不可达/指纹不一致）；可重试回 idle。
class PairingFlowFailed extends PairingFlowState {
  const PairingFlowFailed(this.message);

  final String message;
}

/// 成功：双向写 peer 表完成（toast+关弹层由 UI 层消费）。
class PairingFlowSuccess extends PairingFlowState {
  const PairingFlowSuccess(this.peerName);

  final String peerName;
}

class PairingFlowCubit extends Cubit<PairingFlowState> {
  PairingFlowCubit({
    required Future<PairingHostService> hostService,
    required Future<PairingClientService> clientService,
    required this.deviceIdentityService,
    required this.transport,
    this.onPaired,
  })  : _hostService = hostService,
        _clientService = clientService,
        super(const PairingFlowIdle());

  final Future<PairingHostService> _hostService;
  final Future<PairingClientService> _clientService;
  final DeviceIdentityService deviceIdentityService;
  final PairingEnrollTransport transport;

  /// 配对成功钩子（UI 层注入 serviceLocator.refreshPairedPeers——
  /// 概览/设备两页的已配对列表即时刷新；测试可省略）。
  final Future<void> Function()? onPaired;

  /// 「我的二维码」：生成本机配对载荷（被扫方）。
  Future<void> startQrShow() async {
    emit(const PairingFlowRunning(PairingMode.qrShow));
    try {
      final host = await _hostService;
      final payload = await host.buildQrPayload();
      emit(PairingFlowQrShow(payload));
    } catch (_) {
      emit(const PairingFlowFailed('二维码生成失败，请重试'));
    }
  }

  /// 「扫一扫」：进入相机取景（扫码方）。
  void startScan() => emit(const PairingFlowRunning(PairingMode.scan));

  /// 「输密码」：进入密码表单（发起方）。
  void startPassword() =>
      emit(const PairingFlowRunning(PairingMode.password));

  /// 扫码结果回调（MobileScanner onDetect）。
  ///
  /// 非 NASPAIR4 格式忽略（继续取景等下一帧）；有效则走 enroll 闭环。
  Future<void> handleScanned(String raw) async {
    if (state is! PairingFlowRunning ||
        (state as PairingFlowRunning).mode != PairingMode.scan) {
      return; // 防重复提交（enroll 进行中后到的帧忽略）
    }
    final payload = PairingPayload.decode(raw);
    if (payload == null) return;
    await _enrollQr(payload);
  }

  /// 密码提交（host:port 为对方地址——阶段 1 手动输入，阶段 2 发现预填）。
  Future<void> submitPassword({
    required String password,
    required String host,
    required int port,
  }) async {
    if (state is! PairingFlowRunning ||
        (state as PairingFlowRunning).mode != PairingMode.password) {
      return;
    }
    final identity = await deviceIdentityService.identity;
    final client = await _clientService;

    final sealed = await client.buildPasswordEnroll(
      password: password,
      fingerprint: identity.fingerprint,
      deviceName: identity.deviceName,
      model: identity.model,
      listenPort: serviceLocator.hostPort,
    );
    final sealedResponse = await transport.postEnroll(
      host: host,
      port: port,
      path: PairPasswordEndpoint.path,
      sealed: sealed,
    );
    if (sealedResponse == null) {
      emit(const PairingFlowFailed('无法连接对方或密码错误'));
      return;
    }
    final result = await client.consumePasswordResponse(
      password: password,
      sealedResponse: sealedResponse,
      host: host,
      port: port,
    );
    if (result == null) {
      emit(const PairingFlowFailed('应答校验失败，配对未完成'));
      return;
    }
    await onPaired?.call();
    emit(PairingFlowSuccess(result.peer.name));
  }

  /// 失败后重试（回三入口重新选择）。
  void retry() {
    if (state is PairingFlowFailed) emit(const PairingFlowIdle());
  }

  /// 任意态返回三入口。
  void backToIdle() => emit(const PairingFlowIdle());

  Future<void> _enrollQr(PairingPayload payload) async {
    // 进入 enroll 后切出 scan，避免相机连帧重复提交
    emit(const PairingFlowRunning(PairingMode.qrShow));
    final identity = await deviceIdentityService.identity;
    final client = await _clientService;

    final package = await client.buildQrEnroll(
      payload: payload,
      fingerprint: identity.fingerprint,
      deviceName: identity.deviceName,
      model: identity.model,
      listenPort: serviceLocator.hostPort,
    );
    final sealedResponse = await transport.postEnroll(
      host: payload.host,
      port: payload.port,
      path: PairingEndpoint.path,
      sealed: package.sealed,
      expectedFingerprint: payload.fingerprint,
      extraBody: {
        'client_pub': package.clientPublicKey,
        'ticket': payload.ticket,
      },
    );
    if (sealedResponse == null) {
      emit(const PairingFlowFailed('无法连接对方或配对被拒绝'));
      return;
    }
    final result = await client.consumeQrResponse(
      payload: payload,
      sealedResponse: sealedResponse,
      sessionKey: package.sessionKey,
    );
    if (result == null) {
      emit(const PairingFlowFailed('应答校验失败（指纹不一致），配对未完成'));
      return;
    }
    await onPaired?.call();
    emit(PairingFlowSuccess(result.peer.name));
  }
}
