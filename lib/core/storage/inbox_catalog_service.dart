import 'dart:io';

import 'package:path/path.dart' as p;

import 'media_library_service.dart';
import 'media_scanner.dart';
import 'share_writer.dart';
import 'storage_constants.dart';
import 'storage_path_policy.dart';
import 'storage_root_store.dart';

/// 对端写入编目：落当前共享根下 `inbox/<peerFingerprint>/`，并触发 MediaStore 扫描。
///
/// 归属 core/storage（doc/01 §五 E3）：devices 互传与 nas 上传共用，禁止 features 互引。
class InboxCatalogService {
  InboxCatalogService({
    required this.rootStore,
    required this.shareWriter,
    MediaScanner? mediaScanner,
    MediaLibraryService? mediaLibrary,
  })  : _scanner = mediaScanner ?? MediaScanner(),
        _mediaLibrary = mediaLibrary;

  final StorageRootStore rootStore;
  final ShareWriter shareWriter;
  final MediaScanner _scanner;
  final MediaLibraryService? _mediaLibrary;

  static const catalogFolder = StorageConstants.inboxFolder;

  /// 安全子目录名（仅十六进制指纹字符）。
  static String peerDirName(String peerFingerprint) {
    final safe = peerFingerprint.replaceAll(RegExp(r'[^a-fA-F0-9]'), '');
    return safe.isEmpty ? 'unknown' : safe;
  }

  /// 相对当前共享根的专属目录，如 `inbox/abcd…`。
  static String relativeDirFor(String peerFingerprint) =>
      p.join(catalogFolder, peerDirName(peerFingerprint));

  Future<Directory> ensurePeerCatalog(String peerFingerprint) async {
    final root = await rootStore.ensureCurrent();
    if (root.revoked || !root.isPath) {
      throw StateError('share root unavailable');
    }
    final dir = Directory(
      p.join(root.uriOrPath, relativeDirFor(peerFingerprint)),
    );
    await dir.create(recursive: true);
    return dir;
  }

  Future<ShareWriteResult> receiveFile({
    required String peerFingerprint,
    required String preferredFileName,
    required List<int> bytes,
  }) async {
    await ensurePeerCatalog(peerFingerprint);
    final written = await shareWriter.writeBytes(
      preferredFileName: p.basename(preferredFileName),
      bytes: bytes,
      relativeDir: relativeDirFor(peerFingerprint),
    );
    await _afterWrite(written.absolutePath);
    return written;
  }

  /// 大文件流式落盘到专属目录；调用方负责写入并 close sink，完成后应调用 [notifyWritten]。
  Future<({IOSink sink, ShareWriteResult result})> openReceiveSink({
    required String peerFingerprint,
    required String preferredFileName,
    int? expectedLength,
    String? appendToPath,
  }) async {
    await ensurePeerCatalog(peerFingerprint);
    return shareWriter.openWriteSink(
      preferredFileName: p.basename(preferredFileName),
      expectedLength: expectedLength,
      appendToPath: appendToPath,
      relativeDir: relativeDirFor(peerFingerprint),
    );
  }

  Future<void> notifyWritten(String absolutePath) => _afterWrite(absolutePath);

  Future<void> _afterWrite(String absolutePath) async {
    // 外置卷写入不扫进系统媒体库（定案隔离）。
    if (await shouldScanIntoMediaStore(absolutePath)) {
      await _scanner.scanPath(absolutePath);
      _mediaLibrary?.invalidateCache();
    }
  }
}
