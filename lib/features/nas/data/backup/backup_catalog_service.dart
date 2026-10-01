import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/storage/share_writer.dart';
import '../../../../core/storage/storage_root_store.dart';

/// 备份接收编目：落当前共享根下 `backup/<peerFingerprint>/`（决策 #14）。
class BackupCatalogService {
  BackupCatalogService({
    required this.rootStore,
    required this.shareWriter,
  });

  final StorageRootStore rootStore;
  final ShareWriter shareWriter;

  static const catalogFolder = 'backup';

  /// 为对端备份预创建目录；返回绝对路径。
  Future<Directory> ensurePeerCatalog(String peerFingerprint) async {
    final root = await rootStore.ensureCurrent();
    if (root.revoked || !root.isPath) {
      throw StateError('share root unavailable');
    }
    final safe = peerFingerprint.replaceAll(RegExp(r'[^a-fA-F0-9]'), '');
    final dir = Directory(
      p.join(root.uriOrPath, catalogFolder, safe.isEmpty ? 'unknown' : safe),
    );
    await dir.create(recursive: true);
    return dir;
  }

  /// 写入备份文件（经 ShareWriter 唯一写入口，带 peer 前缀目录名）。
  Future<ShareWriteResult> receiveBackupFile({
    required String peerFingerprint,
    required String preferredFileName,
    required List<int> bytes,
  }) async {
    await ensurePeerCatalog(peerFingerprint);
    final safe = peerFingerprint.replaceAll(RegExp(r'[^a-fA-F0-9]'), '');
    // ShareWriter 只接受文件名；先写根再移入 catalog，避免改写 Writer 契约。
    final written = await shareWriter.writeBytes(
      preferredFileName: p.basename(preferredFileName),
      bytes: bytes,
    );
    final root = await rootStore.ensureCurrent();
    final destDir = Directory(
      p.join(root.uriOrPath, catalogFolder, safe.isEmpty ? 'unknown' : safe),
    );
    await destDir.create(recursive: true);
    final dest = File(p.join(destDir.path, written.fileName));
    if (p.normalize(written.absolutePath) != p.normalize(dest.path)) {
      await File(written.absolutePath).rename(dest.path);
    }
    return ShareWriteResult(
      absolutePath: dest.path,
      fileName: written.fileName,
      rootId: written.rootId,
    );
  }
}
