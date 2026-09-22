import 'dart:io';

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
  ShareWriter({required StorageRootStore rootStore}) : _roots = rootStore;

  final StorageRootStore _roots;

  /// 将 [bytes] 写入当前共享根；重名自动加后缀（`name (1).ext`）。
  Future<ShareWriteResult> writeBytes({
    required String preferredFileName,
    required List<int> bytes,
  }) async {
    final root = await _roots.ensureCurrent();
    if (root.revoked) {
      throw const AppException(
        code: 'storage_unavailable',
        message: '当前共享位置不可用，请在设置中更换',
      );
    }
    if (root.kind != StorageRootKind.path) {
      // SAF 写通道阶段 4 接；本阶段仅 path 根可写。
      throw const AppException(
        code: 'storage_kind_unsupported',
        message: '当前共享位置类型暂不支持写入，请改回本机 Documents',
      );
    }

    await _ensureSpace(root.uriOrPath, bytes.length);

    final dir = Directory(root.uriOrPath);
    await dir.create(recursive: true);
    final uniqueName = await _uniqueName(dir, preferredFileName);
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
  Future<({IOSink sink, ShareWriteResult result})> openWriteSink({
    required String preferredFileName,
    int? expectedLength,
  }) async {
    final root = await _roots.ensureCurrent();
    if (root.revoked || root.kind != StorageRootKind.path) {
      throw const AppException(
        code: 'storage_unavailable',
        message: '当前共享位置不可用',
      );
    }
    if (expectedLength != null) {
      await _ensureSpace(root.uriOrPath, expectedLength);
    }

    final dir = Directory(root.uriOrPath);
    await dir.create(recursive: true);
    final uniqueName = await _uniqueName(dir, preferredFileName);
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

  Future<void> _ensureSpace(String dirPath, int needBytes) async {
    try {
      final free = await _freeBytes(dirPath);
      if (free != null &&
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

  Future<int?> _freeBytes(String dirPath) async {
    try {
      if (Platform.isWindows) {
        // Windows 无便携 StatFs；跳过预检。
        return null;
      }
      // 粗检：对父路径执行 `df` 不可移植；Android 用 /proc 太重。
      // 阶段 2：预检留给后续 StatFs 桥；此处返回 null。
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

  /// `photo.jpg` → `photo (1).jpg` → `photo (2).jpg` …
  Future<String> _uniqueName(Directory dir, String preferred) async {
    final base = p.basename(preferred).trim();
    final safe = base.isEmpty ? 'file' : base;
    final candidate = File(p.join(dir.path, safe));
    if (!await candidate.exists()) return safe;

    final stem = p.basenameWithoutExtension(safe);
    final ext = p.extension(safe);
    for (var i = 1; i < 10000; i++) {
      final name = '$stem ($i)$ext';
      if (!await File(p.join(dir.path, name)).exists()) return name;
    }
    return '$stem (${DateTime.now().millisecondsSinceEpoch})$ext';
  }
}
