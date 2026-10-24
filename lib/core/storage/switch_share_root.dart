import 'dart:io';

import 'package:path/path.dart' as p;

import '../common/app_exception.dart';
import 'storage_constants.dart';
import 'storage_root.dart';
import 'storage_root_store.dart';
import 'storage_volumes.dart';

/// 将共享写根切到某文件系统目录（含 OTG 路径根；SAF 另议）。
class SwitchShareRoot {
  SwitchShareRoot({
    required StorageRootStore rootStore,
    StorageVolumes? volumes,
  })  : _roots = rootStore,
        _volumes = volumes ?? StorageVolumes();

  final StorageRootStore _roots;
  final StorageVolumes _volumes;

  /// 用户点选卷根或任意目录后调用。
  ///
  /// [nestShareFolder] 为 true 时，若所选目录名不是 [StorageConstants.folderName]，
  /// 则在其下创建/使用 `diubangfiles` 作为写根（避免把整盘根当 inbox）。
  Future<StorageRoot> toDirectory(
    String selectedPath, {
    bool nestShareFolder = true,
    String? displayName,
  }) async {
    final trimmed = selectedPath.trim();
    if (trimmed.isEmpty) {
      throw const AppException(
        code: 'storage_path_empty',
        message: '未选择目录',
      );
    }
    if (isAppPrivateStoragePath(trimmed)) {
      throw const AppException(
        code: 'storage_private_forbidden',
        message: '禁止使用应用私有目录作为落盘位置',
      );
    }

    final target = await resolveWritableShareDir(
      trimmed,
      nestShareFolder: nestShareFolder,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    final name = displayName?.trim().isNotEmpty == true
        ? displayName!.trim()
        : await _suggestDisplayName(target.path);

    // 同一绝对路径复用已有根 id，避免历史里堆重复项。
    final existing = await _findByPath(target.path);
    final root = StorageRoot(
      id: existing?.id ?? 'path_$now',
      kind: StorageRootKind.path,
      uriOrPath: target.path,
      displayName: name,
      addedAtMs: existing?.addedAtMs ?? now,
    );
    await _roots.setCurrent(root);
    return root;
  }

  /// 把已在列表中的历史根重新设为当前写根（先做可写探测）。
  Future<StorageRoot> toExisting(StorageRoot root) async {
    if (root.revoked) {
      throw const AppException(
        code: 'storage_revoked',
        message: '该位置已失效，请重新选择',
      );
    }
    if (root.kind != StorageRootKind.path) {
      throw const AppException(
        code: 'storage_kind_unsupported',
        message: '当前仅支持文件夹路径共享根',
      );
    }
    if (isAppPrivateStoragePath(root.uriOrPath)) {
      throw const AppException(
        code: 'storage_private_forbidden',
        message: '禁止使用应用私有目录作为落盘位置',
      );
    }
    await resolveWritableShareDir(root.uriOrPath, nestShareFolder: false);
    await _roots.setCurrent(root);
    return root;
  }

  Future<List<StorageVolumeInfo>> listVolumes() => _volumes.list();

  Future<StorageRoot?> _findByPath(String absolutePath) async {
    final normalized = _norm(absolutePath);
    for (final r in await _roots.listRoots()) {
      if (r.kind == StorageRootKind.path && _norm(r.uriOrPath) == normalized) {
        return r;
      }
    }
    return null;
  }

  Future<String> _suggestDisplayName(String absolutePath) async {
    final normalized = _norm(absolutePath);
    if (normalized.endsWith('/download/${StorageConstants.folderName}') ||
        normalized.endsWith('/downloads/${StorageConstants.folderName}')) {
      return StorageConstants.displayPathLabel;
    }

    final volumes = await _volumes.list();
    for (final vol in volumes) {
      final vp = _norm(vol.path);
      if (normalized == vp || normalized.startsWith('$vp/')) {
        final label = vol.description.trim().isEmpty
            ? (vol.isExternal ? '外置存储' : '本机存储')
            : vol.description.trim();
        final leaf = p.basename(absolutePath);
        if (leaf == StorageConstants.folderName) {
          return vol.isExternal ? 'U盘/$leaf' : '$label/$leaf';
        }
        return vol.isExternal ? 'U盘/$leaf' : '$label/$leaf';
      }
    }

    final parent = p.basename(p.dirname(absolutePath));
    final leaf = p.basename(absolutePath);
    if (parent.isEmpty || parent == '.' || parent == '/') {
      return leaf;
    }
    return '$parent/$leaf';
  }
}

/// 解析并探测可写共享目录。
Future<Directory> resolveWritableShareDir(
  String selectedPath, {
  bool nestShareFolder = true,
}) async {
  var path = selectedPath.trim().replaceAll('\\', '/');
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path.isEmpty) {
    throw const AppException(
      code: 'storage_path_empty',
      message: '未选择目录',
    );
  }

  Directory dir = Directory(path);
  if (nestShareFolder) {
    final leaf = p.basename(dir.path);
    if (leaf != StorageConstants.folderName) {
      dir = Directory(p.join(dir.path, StorageConstants.folderName));
    }
  }
  if (isAppPrivateStoragePath(dir.path)) {
    throw const AppException(
      code: 'storage_private_forbidden',
      message: '禁止使用应用私有目录作为落盘位置',
    );
  }

  try {
    await dir.create(recursive: true);
    final probe = File(p.join(dir.path, '.write_probe'));
    await probe.writeAsString('ok', flush: true);
    await probe.delete();
  } on FileSystemException catch (e) {
    throw AppException(
      code: 'storage_not_writable',
      message: '目录不可写：${dir.path}',
      originalError: e,
    );
  }

  return dir;
}

String _norm(String path) =>
    path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '').toLowerCase();
