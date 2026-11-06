/// NAS FGS 运行时与 UI 之间的契约（saveData 键 + sendData 事件名）。
///
/// 权威分工与时序见 docs/FGS和UI双引擎交互策略.md。
abstract final class NasRuntimeTaskContract {
  static const runtimeStateKey = 'nas_runtime_state';
  static const runtimeErrorKey = 'nas_runtime_error';

  static const stateStarting = 'starting';
  static const stateRunning = 'running';
  static const stateError = 'error';
  static const stateStopped = 'stopped';

  /// UI → FGS：传输忙态（抬升通知文案）。
  static const eventTransferBusy = 'transfer_busy';
  static const eventTransferIdle = 'transfer_idle';

  /// UI → FGS：开始/结束配对展示轮次（QR + 密码）。
  static const eventBeginDisplayRound = 'begin_display_round';
  static const eventEndDisplayRound = 'end_display_round';

  /// FGS → UI：展示轮次结果（带 requestId）。
  static const eventDisplayRoundResult = 'display_round_result';

  /// FGS → UI：enroll 落库后刷新 peers。
  static const eventPairingSettled = 'pairing_settled';

  /// UI → FGS：主动组播 / 拉在线快照。
  static const eventAnnounceNow = 'announce_now';
  static const eventRequestPresence = 'request_presence';

  /// UI → FGS：网络丢失只 stop 发现；恢复/强制冷启；探测离线已配对。
  static const eventStopDiscoveryNetworkLost = 'stop_discovery_network_lost';
  static const eventForceDiscoveryColdStart = 'force_discovery_cold_start';
  static const eventProbeOfflinePaired = 'probe_offline_paired';

  /// FGS → UI：在线权威快照（整表替换 UI PeerRegistry）。
  static const eventPresenceSnapshot = 'presence_snapshot';

  /// 通知栏「停止」按钮 id（用户终止信号）。
  static const notificationStopButtonId = 'nas_stop';

  /// FGS → UI：用户终止（关通知停止 / 划掉导致的开关已关）。
  static const eventUserTerminated = 'user_terminated';
}
