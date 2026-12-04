import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../common/key_value_store.dart';
import 'nas_runtime_foreground.dart';
import 'nas_runtime_task_contract.dart';

/// 冷总线：磁盘世代 + 跨 Engine 失效通知。
///
/// 业务键仍由各 Store 写入；本类只负责 `generation++` 与 IPC。
/// 见 docs/FGS与UI双引擎数据同步策略.md。
class SharedReplicaStore {
  SharedReplicaStore({required KeyValueStore keyValueStore}) : _kv = keyValueStore;

  static const generationKey = 'shared_replica.generation';

  final KeyValueStore _kv;

  int _localGeneration = 0;

  /// 对侧失效后执行（由 ServiceLocator 注入：reload 派生缓存 / announce 等）。
  Future<void> Function(String reason)? onApply;

  /// 本侧是否在 FGS isolate（决定 IPC 方向）。
  bool Function()? isFgsIsolate;

  int get localGeneration => _localGeneration;

  /// 启动时对齐磁盘世代（不触发钩子）。
  Future<void> warmLocalGeneration() async {
    await _kv.reload();
    _localGeneration = _kv.getInt(generationKey) ?? 0;
  }

  /// 业务已写盘后调用：bump generation 并通知对侧。
  Future<int> commit({required String reason}) async {
    final next = (_kv.getInt(generationKey) ?? _localGeneration) + 1;
    await _kv.setInt(generationKey, next);
    _localGeneration = next;
    await _publish(generation: next, reason: reason);
    return next;
  }

  /// 对侧 IPC 或主动拉取：按 generation 决定是否 reload + apply。
  Future<void> applyRemote({
    required int generation,
    required String reason,
  }) async {
    if (generation > 0 && generation <= _localGeneration) {
      return;
    }
    await _kv.reload();
    final diskGen = _kv.getInt(generationKey) ?? 0;
    if (diskGen < _localGeneration) {
      return;
    }
    _localGeneration = diskGen > generation ? diskGen : generation;
    final hook = onApply;
    if (hook != null) {
      await hook(reason);
    }
  }

  Future<void> _publish({
    required int generation,
    required String reason,
  }) async {
    final payload = <String, Object>{
      'event': NasRuntimeTaskContract.eventSharedReplicaChanged,
      'generation': generation,
      'reason': reason,
    };
    final fgs = isFgsIsolate?.call() ?? false;
    if (fgs) {
      FlutterForegroundTask.sendDataToMain(payload);
      return;
    }
    if (await NasRuntimeForeground.isRunning()) {
      FlutterForegroundTask.sendDataToTask(payload);
    }
  }
}
