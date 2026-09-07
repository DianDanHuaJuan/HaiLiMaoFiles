import '../../core/common/key_value_store.dart';

/// Central dependency registry (core services register first).
/// Phase 0 skeleton: keyValueStore only; feature services are
/// attached per-phase in later milestones (doc/02 §3.1).
Future<void> configureDependencies({
  required KeyValueStore keyValueStore,
}) async {
  await ServiceLocator().init(keyValueStore: keyValueStore);
}

class ServiceLocator {
  static final ServiceLocator _instance = ServiceLocator._internal();
  factory ServiceLocator() => _instance;
  ServiceLocator._internal();

  KeyValueStore? _keyValueStore;

  Future<void> init({required KeyValueStore keyValueStore}) async {
    _keyValueStore = keyValueStore;
  }

  KeyValueStore get keyValueStore => _keyValueStore!;
}

final serviceLocator = ServiceLocator();
