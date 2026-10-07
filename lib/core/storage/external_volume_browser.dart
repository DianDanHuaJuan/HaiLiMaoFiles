import 'dart:io';

import 'package:path/path.dart' as p;

import '../file_provider/file_entry.dart';
import 'storage_volumes.dart';

/// 外置卷文件夹浏览（定案：不做分类墙、不做自建媒体索引）。
class ExternalVolumeBrowser {
  ExternalVolumeBrowser({StorageVolumes? volumes})
      : _volumes = volumes ?? StorageVolumes();

  static const rootIdPrefix = 'extvol:';

  final StorageVolumes _volumes;

  Future<List<StorageVolumeInfo>> listExternalVolumes() async {
    final all = await _volumes.list();
    // 非主卷即视为外置（部分机型 OTG 的 isRemovable 标志不可靠）。
    return all
        .where((v) => !v.isPrimary && v.path.isNotEmpty)
        .toList(growable: false);
  }

  String rootIdFor(String volumePath) => '$rootIdPrefix${_norm(volumePath)}';

  String? volumePathFromRootId(String rootId) {
    if (!rootId.startsWith(rootIdPrefix)) return null;
    return rootId.substring(rootIdPrefix.length);
  }

  /// [relativePath] 相对卷根；空=卷根。
  Future<List<FileEntry>> listDirectory({
    required String volumePath,
    required String volumeLabel,
    String relativePath = '',
  }) async {
    final root = _norm(volumePath);
    if (root.isEmpty) return const [];
    final dirPath = relativePath.isEmpty
        ? root
        : p.join(root, relativePath.replaceAll('/', p.separator));
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const [];

    final rootId = rootIdFor(root);
    final out = <FileEntry>[];
    await for (final entity in dir.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      final isDir = entity is Directory;
      if (entity is! File && entity is! Directory) continue;
      final rel = relativePath.isEmpty
          ? name
          : '$relativePath/$name'.replaceAll('\\', '/');
      var size = 0;
      var modified = 0;
      try {
        final st = await entity.stat();
        size = isDir ? 0 : st.size;
        modified = st.modified.millisecondsSinceEpoch;
      } catch (_) {}
      out.add(
        FileEntry(
          name: name,
          relativePath: rel.replaceAll('\\', '/'),
          rootId: rootId,
          rootDisplayName: volumeLabel,
          isDirectory: isDir,
          sizeBytes: size,
          modifiedAtMs: modified,
          absolutePath: entity.path,
        ),
      );
    }
    out.sort((a, b) {
      if (a.isDirectory != b.isDirectory) {
        return a.isDirectory ? -1 : 1;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  Future<bool> deleteEntry({
    required String volumePath,
    required String relativePath,
  }) async {
    final abs = relativePath.isEmpty
        ? volumePath
        : p.join(volumePath, relativePath.replaceAll('/', p.separator));
    final file = File(abs);
    final dir = Directory(abs);
    try {
      if (await file.exists()) {
        await file.delete();
        return true;
      }
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// 卷是否仍挂载（拔盘检测）。
  Future<bool> isVolumeMounted(String volumePath) async {
    final list = await listExternalVolumes();
    final target = _norm(volumePath);
    return list.any((v) => _norm(v.path) == target);
  }

  /// 解析外置卷上的文件；路径必须落在已挂载的非主卷内。
  Future<File?> resolveFile({
    required String volumePath,
    required String relativePath,
  }) async {
    final root = _norm(volumePath);
    if (root.isEmpty) return null;
    if (!await isVolumeMounted(root)) return null;
    final rel = relativePath.replaceAll('\\', '/').trim();
    if (rel.isEmpty ||
        rel.contains('..') ||
        rel.startsWith('/') ||
        rel.contains('\x00')) {
      return null;
    }
    final abs = _norm(p.join(root, rel.replaceAll('/', p.separator)));
    if (abs != root && !abs.startsWith('$root/')) return null;
    final file = File(abs.replaceAll('/', p.separator));
    if (!await file.exists()) return null;
    return file;
  }

  String _norm(String path) =>
      path.trim().replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
}
