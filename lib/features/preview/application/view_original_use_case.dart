import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../app/di/service_locator.dart';
import '../../../core/file_provider/file_entry.dart';
import '../../../core/protocol/nas_api_paths.dart';
import '../../../core/storage/media_library_service.dart';
import '../../../core/storage/public_media_saver.dart';
import '../presentation/cubit/gallery_original_download_state.dart';

/// 查看原图：本机路径 / MediaStore 物化 / 对端 content 下载。
class ViewOriginalUseCase {
  const ViewOriginalUseCase();

  Future<File> cacheFileFor(FileEntry entry) async {
    final dir = await getTemporaryDirectory();
    final cacheDir = Directory(p.join(dir.path, 'wenjian_original_previews'));
    await cacheDir.create(recursive: true);
    final safe = '${entry.rootId}_${entry.relativePath}'
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File(p.join(cacheDir.path, safe));
  }

  /// 返回更新后的原图态；失败时 [GalleryOriginalDownloadState.hasFailure]。
  Future<GalleryOriginalDownloadState> call({
    required FileEntry entry,
    required bool isSelf,
    String? peerFingerprint,
    String? knownLocalPath,
    void Function(double progress)? onProgress,
  }) async {
    if (isSelf) {
      final path = knownLocalPath ?? entry.absolutePath;
      if (path != null && path.isNotEmpty && await File(path).exists()) {
        return GalleryOriginalDownloadState(localPath: path);
      }
      if (entry.rootId == MediaLibraryService.rootId ||
          (entry.contentUri != null && entry.contentUri!.isNotEmpty)) {
        final lib = serviceLocator.mediaLibraryService();
        final asset = await lib.findByRelativePath(entry.relativePath);
        if (asset == null) {
          return const GalleryOriginalDownloadState(errorMessage: '原图不可用');
        }
        if (asset.absolutePath != null &&
            asset.absolutePath!.isNotEmpty &&
            await File(asset.absolutePath!).exists()) {
          return GalleryOriginalDownloadState(localPath: asset.absolutePath);
        }
        final dest = await cacheFileFor(entry);
        final bytes = await lib.readBytes(asset);
        if (bytes == null || bytes.isEmpty) {
          return const GalleryOriginalDownloadState(errorMessage: '原图读取失败');
        }
        await dest.writeAsBytes(bytes, flush: true);
        return GalleryOriginalDownloadState(localPath: dest.path);
      }
      return const GalleryOriginalDownloadState(errorMessage: '原图不可用');
    }

    final fp = peerFingerprint;
    if (fp == null || fp.isEmpty) {
      return const GalleryOriginalDownloadState(errorMessage: '原图不可用');
    }
    final dest = await cacheFileFor(entry);
    if (await dest.exists() && await dest.length() > 0) {
      return GalleryOriginalDownloadState(localPath: dest.path);
    }
    final n = await serviceLocator.peerApiClient().downloadToFile(
          fp,
          NasApiPaths.filesContent,
          destFile: dest,
          query: {
            'rootId': entry.rootId,
            'path': entry.relativePath,
          },
          onBytes: (c) {
            final total = entry.sizeBytes;
            if (total <= 0) return;
            onProgress?.call((c / total).clamp(0.0, 1.0));
          },
        );
    if (n == null || n <= 0) {
      return const GalleryOriginalDownloadState(errorMessage: '原图下载失败');
    }
    return GalleryOriginalDownloadState(localPath: dest.path);
  }
}

/// 将已就绪原图保存到系统相册。
class SaveOriginalUseCase {
  SaveOriginalUseCase({PublicMediaSaver? saver})
      : _saver = saver ?? PublicMediaSaver();

  final PublicMediaSaver _saver;

  Future<GalleryOriginalDownloadState> call({
    required GalleryOriginalDownloadState current,
    required String displayName,
  }) async {
    final path = current.localPath;
    if (path == null || path.isEmpty) {
      return current.copyWith(errorMessage: '原图不可用');
    }
    final uri = await _saver.saveFile(
      absolutePath: path,
      displayName: displayName,
    );
    if (uri == null) {
      return current.copyWith(
        isSaving: false,
        errorMessage: '保存到相册失败',
      );
    }
    return current.copyWith(
      isSaving: false,
      publicUri: uri,
      errorMessage: null,
    );
  }
}
