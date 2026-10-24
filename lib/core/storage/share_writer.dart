import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../common/app_exception.dart';
import 'storage_constants.dart';
import 'storage_root.dart';
import 'storage_root_store.dart';

/// 写入结果。
class ShareWriteResult {
  const ShareWriteResult({
    required this.absolutePath,
    required this.fileName,
    required this.rootId,
  });

  final String absolutePath;
  final String fileName;
  final String rootId;
}

/// 唯一接收写入口（doc/02 share_writer；决策 #14：只写当前根，不自动切盘）。
class ShareWriter {
  ShareWriter({
    required StorageRootStore rootStore,
    Future<int?> Function(String dirPath)? freeBytesReader,
  })  : _roots = rootStore,
        _freeBytesReader = freeBytesReader ?? _platformFreeBytes;

  final StorageRootStore _roots;
  final Future<int?> Function(String dirPath) _freeBytesReader;

  static const _statsChannel = MethodChannel('com.diubangwenjian/system_stats');

  /// 将 [bytes] 写入当前共享根；重名自动加后缀。
  ///
  /// [relativeDir] 为根下相对子目录（如 `图片`），禁止 `..` / 绝对路径。
  /// [numericCollisionSuffix] 为 true 时用 `name1.ext`（备份定案）；默认 `name (1).ext`。
  Future<ShareWriteResult> writeBytes({
    required String preferredFileName,
    required List<int> bytes,
    String relativeDir = '',
    bool numericCollisionSuffix = false,
  }) async {
    final root = await _roots.ensureCurrent();
    if (root.revoked) {
      throw const AppException(
        code: 'storage_unavailable',
        message: '当前共享位置不可用，请在设置中更换',
      );
    }
    if (root.kind != StorageRootKind.path) {
      throw const AppException(
        code: 'storage_kind_unsupported',
        message: '当前共享位置类型暂不支持写入，请改回本机 Download',
      );
    }
    if (isAppPrivateStoragePath(root.uriOrPath)) {
      throw const AppException(
        code: 'storage_private_forbidden',
        message: '禁止写入应用私有目录，请在设置中更换落盘位置',
      );
    }

    await _ensureSpace(root.uriOrPath, bytes.length);

    final dir = await _resolveWriteDir(root.uriOrPath, relativeDir);
    final uniqueName = await _uniqueName(
      dir,
      preferredFileName,
      numericSuffix: numericCollisionSuffix,
    );
    final file = File(p.join(dir.path, uniqueName));
    try {
      await file.writeAsBytes(bytes, flush: true);
    } on FileSystemException catch (e) {
      if (_isNoSpace(e)) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        throw const AppException(
          code: 'storage_no_space',
          message: '存储空间不足，无法写入',
        );
      }
      rethrow;
    }

    return ShareWriteResult(
      absolutePath: file.path,
      fileName: uniqueName,
      rootId: root.id,
    );
  }

  /// 打开当前根下目标文件的写入 sink（大文件流式落盘）；调用方负责 close。
  ///
  /// [appendToPath] 非空且文件存在时追加写入（Range 续传），不再新建重名文件。
  Future<({IOSink sink, ShareWriteResult result})> openWriteSink({
    required String preferredFileName,
    int? expectedLength,
    String? appendToPath,
    String relativeDir = '',
    bool numericCollisionSuffix = false,
  }) async {
    final root = await _roots.ensureCurrent();
    if (root.revoked || root.kind != StorageRootKind.path) {
      throw const AppException(
        code: 'storage_unavailable',
        message: '当前共享位置不可用',
      );
    }
    if (isAppPrivateStoragePath(root.uriOrPath)) {
      throw const AppException(
        code: 'storage_private_forbidden',
        message: '禁止写入应用私有目录，请在设置中更换落盘位置',
      );
    }
    if (expectedLength != null) {
      await _ensureSpace(root.uriOrPath, expectedLength);
    }

    if (appendToPath != null && appendToPath.isNotEmpty) {
      final existing = File(appendToPath);
      if (await existing.exists()) {
        final sink = existing.openWrite(mode: FileMode.append);
        return (
          sink: sink,
          result: ShareWriteResult(
            absolutePath: existing.path,
            fileName: p.basename(existing.path),
            rootId: root.id,
          ),
        );
      }
    }

    final dir = await _resolveWriteDir(root.uriOrPath, relativeDir);
    final uniqueName = await _uniqueName(
      dir,
      preferredFileName,
      numericSuffix: numericCollisionSuffix,
    );
    final file = File(p.join(dir.path, uniqueName));
    final sink = file.openWrite();
    return (
      sink: sink,
      result: ShareWriteResult(
        absolutePath: file.path,
        fileName: uniqueName,
        rootId: root.id,
      ),
    );
  }

  Future<Directory> _resolveWriteDir(String rootPath, String relativeDir) async {
    final trimmed = relativeDir.trim().replaceAll('\\', '/');
    if (trimmed.isEmpty) {
      final dir = Directory(rootPath);
      await dir.create(recursive: true);
      return dir;
    }
    if (trimmed.contains('..') ||
        trimmed.startsWith('/') ||
        p.isAbsolute(trimmed)) {
      throw const AppException(
        code: 'storage_bad_path',
        message: '非法写入子目录',
      );
    }
    final joined = p.normalize(p.join(rootPath, trimmed));
    final canonicalRoot = p.normalize(rootPath);
    if (!p.isWithin(canonicalRoot, joined) && joined != canonicalRoot) {
      throw const AppException(
        code: 'storage_bad_path',
        message: '写入路径越界',
      );
    }
    final dir = Directory(joined);
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _ensureSpace(String dirPath, int needBytes) async {
    try {
      final free = await _freeBytesReader(dirPath);
      if (free != null &&
          free >= 0 &&
          free < needBytes + StorageConstants.reserveBytes) {
        throw const AppException(
          code: 'storage_no_space',
          message: '存储空间不足，无法写入',
        );
      }
    } on AppException {
      rethrow;
    } catch (_) {
      // 探测失败不拦写；依赖写中途 ENOSPC。
    }
  }

  static Future<int?> _platformFreeBytes(String dirPath) async {
    try {
      if (Platform.isAndroid) {
        final raw = await _statsChannel.invokeMethod<dynamic>(
          'getFreeBytes',
          {'path': dirPath},
        );
        if (raw is int) return raw >= 0 ? raw : null;
        if (raw is num) {
          final v = raw.toInt();
          return v >= 0 ? v : null;
        }
        return null;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  bool _isNoSpace(FileSystemException e) {
    final msg = e.message.toLowerCase();
    return msg.contains('no space') ||
        msg.contains('enospc') ||
        e.osError?.errorCode == 28;
  }

  Future<String> _uniqueName(
    Directory dir,
    String preferred, {
    bool numericSuffix = false,
  }) async {
    final base = p.basename(preferred).trim();
    final safe = base.isEmpty ? 'file' : base;
    final candidate = File(p.join(dir.path, safe));
    if (!await candidate.exists()) return safe;

    final stem = p.basenameWithoutExtension(safe);
    final ext = p.extension(safe);
    for (var i = 1; i < 10000; i++) {
      final name = numericSuffix ? '$stem$i$ext' : '$stem ($i)$ext';
      if (!await File(p.join(dir.path, name)).exists()) return name;
    }
    final stamp = DateTime.now().millisecondsSinceEpoch;
    return numericSuffix ? '$stem$stamp$ext' : '$stem ($stamp)$ext';
  }
}
