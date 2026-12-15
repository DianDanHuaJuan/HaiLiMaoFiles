import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../common/app_logger.dart';
import '../file_provider/file_entry.dart';
import '../transfer/stream_transfer_tuning.dart';
import 'incomplete_file.dart';
import 'storage_volumes.dart';

/// 外置卷文件夹浏览（定案：不做分类墙、不做自建媒体索引）。
class ExternalVolumeBrowser {
  ExternalVolumeBrowser({StorageVolumes? volumes})
      : _volumes = volumes ?? StorageVolumes();

  static const rootIdPrefix = 'extvol:';

  final StorageVolumes _volumes;

  /// 可浏览卷：含主卷（内部存储）与 SD/OTG（定案：目录树整机共享存储）。
  Future<List<StorageVolumeInfo>> listBrowsableVolumes() async {
    final all = await _volumes.list();
    final list = all
        .where((v) => v.path.isNotEmpty)
        .toList(growable: false);
    AppLogger.log(
      'listBrowsableVolumes',
      scope: 'extvol',
      details: {
        'allCount': all.length,
        'count': list.length,
        'items': [
          for (final v in list)
            {
              'path': v.path,
              'primary': v.isPrimary,
              'removable': v.isRemovable,
              'writable': v.writable,
              'state': v.state,
            },
        ],
      },
    );
    return list;
  }

  /// 非权威主卷（OTG/SD/USB）；兼容 OEM 误标 primary。
  Future<List<StorageVolumeInfo>> listExternalVolumes() async {
    final all = await listBrowsableVolumes();
    final external = StorageVolumeClassifier.secondaryExternals(all);
    AppLogger.log(
      'listExternalVolumes',
      scope: 'extvol',
      details: {
        'allCount': all.length,
        'externalCount': external.length,
        'external': [
          for (final v in external)
            {
              'path': v.path,
              'removable': v.isRemovable,
              'emulated': v.isEmulated,
              'primary': v.isPrimary,
              'writable': v.writable,
              'state': v.state,
            },
        ],
      },
    );
    return external;
  }

  String rootIdFor(String volumePath) =>
      '$rootIdPrefix${normalizeVolumePath(volumePath)}';

  String? volumePathFromRootId(String rootId) {
    if (!rootId.startsWith(rootIdPrefix)) return null;
    final raw = rootId.substring(rootIdPrefix.length);
    if (raw.isEmpty) return null;
    return normalizeVolumePath(raw);
  }

  /// 是否指向同一卷（跨端：Windows 盘符 / Android `/storage/...`）。
  bool isSameVolumePath(String a, String b) =>
      normalizeVolumePath(a).toLowerCase() ==
      normalizeVolumePath(b).toLowerCase();

  /// 卷路径协议归一。共用入口，仅在盘符形态走 Windows 规则。
  ///
  /// - **Windows 盘符**（`C:` / `C:/` / `C:\`）：盘根统一为 `C:/`
  /// - **Android / POSIX**（`/storage/...`）：去尾 `/`，不改写盘符语义
  static String normalizeVolumePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return trimmed;
    if (_looksLikeWindowsDrive(trimmed)) {
      return _normalizeWindowsDrivePath(trimmed);
    }
    return _normalizePosixVolumePath(trimmed);
  }

  /// 有效浏览 rootId：优先服务端下发，否则本地按路径规则拼接。
  String effectiveRootId(StorageVolumeInfo volume) {
    if (volume.rootId.isNotEmpty) return volume.rootId;
    return rootIdFor(volume.path);
  }

  /// 仅匹配 Windows 盘符形态；`/storage/...` 不会命中。
  static bool _looksLikeWindowsDrive(String path) {
    var n = path.trim().replaceAll('\\', '/');
    n = n.replaceFirst(RegExp(r'^/+'), '');
    return RegExp(r'^[A-Za-z]$').hasMatch(n) ||
        RegExp(r'^[A-Za-z]:').hasMatch(n);
  }

  /// [relativePath] 相对卷根；空=卷根。
  Future<List<FileEntry>> listDirectory({
    required String volumePath,
    required String volumeLabel,
    String relativePath = '',
  }) async {
    // 本机列举仅走 POSIX 规则（安卓挂载点）；勿用盘符规则改写本地 path。
    final root = _normalizePosixVolumePath(volumePath);
    if (root.isEmpty) return const [];
    final dirPath = relativePath.isEmpty
        ? root
        : p.join(root, relativePath.replaceAll('/', p.separator));
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const [];

    final rootId = rootIdFor(root);
    final out = <FileEntry>[];
    try {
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
    } catch (e, st) {
      // 典型：无 MES 时 PathAccessException / FileSystemException。
      AppLogger.log(
        'extvol Directory.list failed',
        scope: 'extvol',
        error: e,
        stackTrace: st,
        details: {
          'volumePath': root,
          'relativePath': relativePath,
          'dirPath': dirPath,
        },
      );
      rethrow;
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
    final rel = relativePath.replaceAll('\\', '/').trim();
    // 禁止删卷根本身。
    if (rel.isEmpty || rel == '.' || rel.contains('..')) return false;
    final abs = p.join(volumePath, rel.replaceAll('/', p.separator));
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

  /// 在卷内创建子目录。父目录须存在；同名已存在返回 `exists`。
  Future<({bool ok, String? relativePath, String? error})> createDirectory({
    required String volumePath,
    required String parentRelativePath,
    required String name,
  }) async {
    final root = _normalizePosixVolumePath(volumePath);
    if (root.isEmpty || !await isVolumeMounted(root)) {
      return (ok: false, relativePath: null, error: 'volume unavailable');
    }
    final parent = parentRelativePath.replaceAll('\\', '/').trim();
    if (parent.contains('..') ||
        parent.startsWith('/') ||
        parent.contains('\x00')) {
      return (ok: false, relativePath: null, error: 'invalid path');
    }
    final folderName = p.basename(name.replaceAll('\\', '/')).trim();
    if (folderName.isEmpty ||
        folderName == '.' ||
        folderName == '..' ||
        folderName.contains('\x00')) {
      return (ok: false, relativePath: null, error: 'invalid name');
    }
    final parentAbs = parent.isEmpty
        ? root
        : _normalizePosixVolumePath(
            p.join(root, parent.replaceAll('/', p.separator)),
          );
    if (parentAbs != root && !parentAbs.startsWith('$root/')) {
      return (ok: false, relativePath: null, error: 'out of scope');
    }
    final parentDir = Directory(parentAbs.replaceAll('/', p.separator));
    if (!await parentDir.exists()) {
      return (ok: false, relativePath: null, error: 'parent missing');
    }
    final joined = p.normalize(p.join(parentDir.path, folderName));
    final joinedPosix = _normalizePosixVolumePath(joined);
    if (joinedPosix != root && !joinedPosix.startsWith('$root/')) {
      return (ok: false, relativePath: null, error: 'out of scope');
    }
    final rel = parent.isEmpty ? folderName : '$parent/$folderName';
    final existing = await FileSystemEntity.type(joined, followLinks: false);
    if (existing != FileSystemEntityType.notFound) {
      return (ok: false, relativePath: rel, error: 'exists');
    }
    try {
      await Directory(joined).create(recursive: false);
      return (ok: true, relativePath: rel, error: null);
    } catch (_) {
      return (ok: false, relativePath: null, error: 'create failed');
    }
  }

  /// 同目录重命名文件或文件夹；不覆盖已存在目标。
  Future<({bool ok, String? relativePath, String? error})> renameEntry({
    required String volumePath,
    required String parentRelativePath,
    required String fromName,
    required String toName,
  }) async {
    final root = _normalizePosixVolumePath(volumePath);
    if (root.isEmpty || !await isVolumeMounted(root)) {
      return (ok: false, relativePath: null, error: 'volume unavailable');
    }
    final parent = parentRelativePath.replaceAll('\\', '/').trim();
    if (parent.contains('..') ||
        parent.startsWith('/') ||
        parent.contains('\x00')) {
      return (ok: false, relativePath: null, error: 'invalid path');
    }
    final from = p.basename(fromName.replaceAll('\\', '/')).trim();
    final to = p.basename(toName.replaceAll('\\', '/')).trim();
    if (from.isEmpty ||
        to.isEmpty ||
        from == '.' ||
        from == '..' ||
        to == '.' ||
        to == '..' ||
        from.contains('\x00') ||
        to.contains('\x00')) {
      return (ok: false, relativePath: null, error: 'invalid name');
    }
    if (from == to) {
      final rel = parent.isEmpty ? from : '$parent/$from';
      return (ok: true, relativePath: rel, error: null);
    }
    final parentAbs = parent.isEmpty
        ? root
        : _normalizePosixVolumePath(
            p.join(root, parent.replaceAll('/', p.separator)),
          );
    if (parentAbs != root && !parentAbs.startsWith('$root/')) {
      return (ok: false, relativePath: null, error: 'out of scope');
    }
    final parentDir = Directory(parentAbs.replaceAll('/', p.separator));
    final fromAbs = p.normalize(p.join(parentDir.path, from));
    final toAbs = p.normalize(p.join(parentDir.path, to));
    final fromPosix = _normalizePosixVolumePath(fromAbs);
    final toPosix = _normalizePosixVolumePath(toAbs);
    if ((fromPosix != root && !fromPosix.startsWith('$root/')) ||
        (toPosix != root && !toPosix.startsWith('$root/'))) {
      return (ok: false, relativePath: null, error: 'out of scope');
    }
    final fromType = await FileSystemEntity.type(fromAbs, followLinks: false);
    if (fromType == FileSystemEntityType.notFound) {
      return (ok: false, relativePath: null, error: 'not found');
    }
    final toType = await FileSystemEntity.type(toAbs, followLinks: false);
    final caseOnly = from.toLowerCase() == to.toLowerCase() && from != to;
    if (toType != FileSystemEntityType.notFound && !caseOnly) {
      final rel = parent.isEmpty ? to : '$parent/$to';
      return (ok: false, relativePath: rel, error: 'exists');
    }
    try {
      if (fromType == FileSystemEntityType.directory) {
        await Directory(fromAbs).rename(toAbs);
      } else {
        await File(fromAbs).rename(toAbs);
      }
      final rel = parent.isEmpty ? to : '$parent/$to';
      return (ok: true, relativePath: rel, error: null);
    } catch (_) {
      return (ok: false, relativePath: null, error: 'rename failed');
    }
  }

  /// 把文件写入卷内某个目录。重名时在主文件名后加序号。不扫进系统相册。
  Future<String?> writeFile({
    required String volumePath,
    required String relativeDir,
    required String fileName,
    required List<int> bytes,
  }) async {
    return writeFileFromStream(
      volumePath: volumePath,
      relativeDir: relativeDir,
      fileName: fileName,
      stream: Stream<List<int>>.value(bytes),
      expectedLength: bytes.length,
    );
  }

  /// 流式写入外置卷目录（边收边写）。
  Future<String?> writeFileFromStream({
    required String volumePath,
    required String relativeDir,
    required String fileName,
    required Stream<List<int>> stream,
    int? expectedLength,
  }) async {
    final root = _normalizePosixVolumePath(volumePath);
    if (root.isEmpty || !await isVolumeMounted(root)) return null;
    final dirRel = relativeDir.replaceAll('\\', '/').trim();
    final baseName = p.basename(fileName.replaceAll('\\', '/')).trim();
    if (baseName.isEmpty ||
        baseName == '.' ||
        baseName == '..' ||
        baseName.contains('\x00')) {
      return null;
    }
    if (dirRel.contains('..') ||
        dirRel.startsWith('/') ||
        dirRel.contains('\x00')) {
      return null;
    }
    final dirAbs = dirRel.isEmpty
        ? root
        : _normalizePosixVolumePath(
            p.join(root, dirRel.replaceAll('/', p.separator)),
          );
    if (dirAbs != root && !dirAbs.startsWith('$root/')) return null;
    final dir = Directory(dirAbs.replaceAll('/', p.separator));
    if (!await dir.exists()) return null;
    final stored = await _uniqueFileName(dir, baseName);
    final file = File(p.join(dir.path, stored));
    final sink = file.openWrite();
    try {
      await for (final chunk in StreamTransferTuning.bufferUploadStream(stream)) {
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      final len = await file.length();
      if (len <= 0) {
        await discardIncompleteFile(file.path);
        return null;
      }
      return stored;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      await discardIncompleteFile(file.path);
      rethrow;
    }
  }

  Future<String> _uniqueFileName(Directory dir, String preferred) async {
    if (!await File(p.join(dir.path, preferred)).exists()) return preferred;
    final stem = p.basenameWithoutExtension(preferred);
    final ext = p.extension(preferred);
    for (var i = 1; i < 10000; i++) {
      final name = '$stem ($i)$ext';
      if (!await File(p.join(dir.path, name)).exists()) return name;
    }
    return '$stem (${DateTime.now().millisecondsSinceEpoch})$ext';
  }

  /// 卷是否仍可访问（拔盘检测）。
  ///
  /// **主判定**：卷根目录 `exists`（不依赖系统卷表枚举，避免安卓 Channel 抖动假 404）。
  /// 枚举仅作发现；此处不再把「不在本次 list 结果里」当成未挂载。
  Future<bool> isVolumeMounted(String volumePath) async {
    final root = normalizeVolumePath(volumePath);
    if (root.isEmpty) return false;
    final native = _nativeVolumePath(root);
    try {
      if (await Directory(native).exists()) return true;
    } catch (e, st) {
      AppLogger.log(
        'isVolumeMounted exists failed',
        scope: 'extvol',
        error: e,
        stackTrace: st,
        details: {'root': root, 'native': native},
      );
    }
    return false;
  }

  /// Portable / 归一化卷路径 → 本机 Directory 路径。
  static String _nativeVolumePath(String normalized) {
    if (_looksLikeWindowsDrive(normalized)) {
      // `C:/` → `C:\`；`C:/Users` → `C:\Users`
      if (RegExp(r'^[A-Za-z]:/$').hasMatch(normalized)) {
        return '${normalized[0]}:\\';
      }
      return normalized.replaceAll('/', r'\');
    }
    return normalized;
  }

  /// 解析已挂载卷上的文件（主卷 / OTG）；相对路径须落在该卷内。
  Future<File?> resolveFile({
    required String volumePath,
    required String relativePath,
  }) async {
    final root = _normalizePosixVolumePath(volumePath);
    if (root.isEmpty) return null;
    if (!await isVolumeMounted(root)) return null;
    final rel = relativePath.replaceAll('\\', '/').trim();
    if (rel.isEmpty ||
        rel.contains('..') ||
        rel.startsWith('/') ||
        rel.contains('\x00')) {
      return null;
    }
    final abs =
        _normalizePosixVolumePath(p.join(root, rel.replaceAll('/', p.separator)));
    if (abs != root && !abs.startsWith('$root/')) return null;
    final file = File(abs.replaceAll('/', p.separator));
    if (!await file.exists()) return null;
    return file;
  }

  /// Android / POSIX 卷：统一 `/`，去掉尾部 `/`（不影响 `/storage/...` 身份）。
  static String _normalizePosixVolumePath(String path) =>
      path.trim().replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

  /// Windows 盘符：与对端 AppPaths.portable 对齐，盘根为 `C:/`。
  static String _normalizeWindowsDrivePath(String path) {
    var n = path.trim().replaceAll('\\', '/');
    final leadingDrive = RegExp(r'^/+([A-Za-z])(:.*)?$').firstMatch(n);
    if (leadingDrive != null) {
      n = '${leadingDrive.group(1)!.toUpperCase()}${leadingDrive.group(2) ?? ':'}';
    }
    if (RegExp(r'^[A-Za-z]$').hasMatch(n)) {
      n = '${n.toUpperCase()}:';
    }
    final drive = RegExp(r'^([A-Za-z]):(.*)$').firstMatch(n);
    if (drive == null) return _normalizePosixVolumePath(path);
    final letter = drive.group(1)!.toUpperCase();
    var rest = drive.group(2) ?? '';
    if (rest.isEmpty || rest == '/') {
      return '$letter:/';
    }
    if (!rest.startsWith('/')) {
      rest = '/$rest';
    }
    // 去掉多余尾 `/`，保留盘根形式。
    rest = rest.replaceAll(RegExp(r'/+$'), '');
    if (rest.isEmpty || rest == '/') {
      return '$letter:/';
    }
    return '$letter:$rest';
  }
}
