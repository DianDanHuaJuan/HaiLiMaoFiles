import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../common/app_logger.dart';
import '../common/key_value_store.dart';
import 'storage_constants.dart';
import 'storage_root.dart';

/// 当前根 + 历史根持久化（doc/02 storage_root_store）。
///
/// - 写只进 [current]；不自动切盘（决策 #14）。
/// - 更换根（含 SAF）时旧根进历史，供联合浏览。
class StorageRootStore {
  StorageRootStore({required KeyValueStore keyValueStore})
      : _kv = keyValueStore;

  final KeyValueStore _kv;

  List<StorageRoot>? _cache;
  String? _currentId;

  /// 确保默认根存在并返回当前写根。
  Future<StorageRoot> ensureCurrent() async {
    await _load();
    final current = _findCurrent();
    if (current != null && !current.revoked) return current;

    final created = await _createDefaultRoot();
    _cache = [...?_cache, created];
    _currentId = created.id;
    await _persist();
    return created;
  }

  Future<StorageRoot?> get current async {
    await _load();
    return _findCurrent();
  }

  Future<List<StorageRoot>> listRoots() async {
    await _load();
    return List.unmodifiable(_cache ?? const []);
  }

  /// 历史根（不含当前；含已撤销，浏览层自行过滤）。
  Future<List<StorageRoot>> historyRoots() async {
    await _load();
    final id = _currentId;
    return (_cache ?? const [])
        .where((r) => r.id != id)
        .toList(growable: false);
  }

  /// 将 [root] 设为当前写根；若为新根则追加进列表。
  Future<void> setCurrent(StorageRoot root) async {
    await _load();
    final list = [...?_cache];
    final index = list.indexWhere((r) => r.id == root.id);
    if (index >= 0) {
      list[index] = root;
    } else {
      list.add(root);
    }
    _cache = list;
    _currentId = root.id;
    await _persist();
    AppLogger.log(
      'Storage current root → ${root.displayName}',
      scope: 'storage',
      details: {'id': root.id, 'kind': root.kind.name},
    );
  }

  Future<void> markRevoked(String rootId) async {
    await _load();
    final list = [...?_cache];
    final index = list.indexWhere((r) => r.id == rootId);
    if (index < 0) return;
    list[index] = list[index].copyWith(revoked: true);
    _cache = list;
    if (_currentId == rootId) {
      _currentId = null;
    }
    await _persist();
  }

  StorageRoot? _findCurrent() {
    final id = _currentId;
    if (id == null) return null;
    for (final r in _cache ?? const <StorageRoot>[]) {
      if (r.id == id) return r;
    }
    return null;
  }

  Future<void> _load() async {
    if (_cache != null) return;
    _currentId = _kv.getString(StorageConstants.kvCurrentRootId);
    final raw = _kv.getString(StorageConstants.kvRootsJson);
    if (raw == null || raw.isEmpty) {
      _cache = [];
      return;
    }
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      _cache = list
          .map((e) => StorageRoot.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      AppLogger.log('storage roots corrupt: $e', scope: 'storage');
      _cache = [];
      _currentId = null;
    }
  }

  Future<void> _persist() async {
    final roots = _cache ?? const <StorageRoot>[];
    await _kv.setString(
      StorageConstants.kvRootsJson,
      jsonEncode(roots.map((r) => r.toJson()).toList()),
    );
    final id = _currentId;
    if (id == null) {
      await _kv.remove(StorageConstants.kvCurrentRootId);
    } else {
      await _kv.setString(StorageConstants.kvCurrentRootId, id);
    }
  }

  /// 解析默认写目录：优先公共 `Download/diubangfiles`，否则应用文档目录同名文件夹。
  Future<StorageRoot> _createDefaultRoot() async {
    final dir = await resolveDefaultShareDirectory();
    final now = DateTime.now().millisecondsSinceEpoch;
    final normalized = dir.path.replaceAll('\\', '/');
    final isPublicDownload = normalized.contains('/Download/') ||
        normalized.contains('/Downloads/');
    return StorageRoot(
      id: 'default_$now',
      kind: StorageRootKind.path,
      uriOrPath: dir.path,
      displayName: isPublicDownload
          ? StorageConstants.displayPathLabel
          : 'app/${StorageConstants.folderName}',
      addedAtMs: now,
    );
  }
}

/// 解析默认可写共享目录（供测试注入旁路）。
Future<Directory> resolveDefaultShareDirectory({
  Future<Directory?> Function()? tryPublicDownload,
  Future<Directory> Function()? appDocuments,
}) async {
  final publicProbe = tryPublicDownload ?? _tryPublicDownloadDir;
  final appDocsFn = appDocuments ?? getApplicationDocumentsDirectory;

  final public = await publicProbe();
  if (public != null) {
    try {
      await public.create(recursive: true);
      final probe = File(p.join(public.path, '.write_probe'));
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return public;
    } catch (e) {
      AppLogger.log(
        'public Download not writable, fallback app docs: $e',
        scope: 'storage',
      );
    }
  }

  final appDocs = await appDocsFn();
  final dir = Directory(p.join(appDocs.path, StorageConstants.folderName));
  await dir.create(recursive: true);
  return dir;
}

Future<Directory?> _tryPublicDownloadDir() async {
  if (!Platform.isAndroid) {
    // 桌面/测试：用应用文档模拟，避免依赖系统公共 Download。
    return null;
  }
  try {
    // 公共 Download（与 LocalSend / 官方非媒体落盘建议一致）；不可写则上层回退。
    final candidate = Directory(
      p.join('/storage/emulated/0', 'Download', StorageConstants.folderName),
    );
    return candidate;
  } catch (_) {
    return null;
  }
}
