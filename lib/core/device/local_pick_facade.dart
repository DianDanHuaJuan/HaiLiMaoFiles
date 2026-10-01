import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'device_file_service.dart';
import 'local_media_picker.dart';
import 'permission_service.dart';

/// 统一本地选取结果（聊天互传 / NAS 上传共用）。
class LocalPickFacadeResult {
  const LocalPickFacadeResult({
    required this.items,
    this.unavailableCount = 0,
  });

  final List<PickedLocalMediaItem> items;
  final int unavailableCount;

  bool get isEmpty => items.isEmpty;
}

/// 本地选文件门面：相册（PhotoManager）+ 任意文件（FilePicker path）。
///
/// 禁止 `withData: true`；调用方一律按 [PickedLocalMediaItem.localPath] 流式读取。
class LocalPickFacade {
  LocalPickFacade({
    DeviceFileService? deviceFiles,
    LocalMediaPicker? mediaPicker,
    PermissionService? permissions,
  })  : _deviceFiles = deviceFiles ?? DeviceFileService(),
        _mediaPicker = mediaPicker ?? const LocalMediaPicker(),
        _permissions = permissions ?? PermissionService();

  final DeviceFileService _deviceFiles;
  final LocalMediaPicker _mediaPicker;
  final PermissionService _permissions;

  PermissionService get permissions => _permissions;

  /// 相册多选（图+视频）。
  Future<LocalPickFacadeResult> pickMedia(
    BuildContext context, {
    int maxAssets = 500,
  }) async {
    final result = await _mediaPicker.pickMedia(context, maxAssets: maxAssets);
    return LocalPickFacadeResult(
      items: result.items,
      unavailableCount: result.unavailableCount,
    );
  }

  /// 系统文件选择器多选（任意类型，仅 path）。
  Future<LocalPickFacadeResult> pickFiles() async {
    final paths = await _deviceFiles.pickUploadFiles();
    if (paths.isEmpty) {
      return const LocalPickFacadeResult(items: []);
    }

    final items = <PickedLocalMediaItem>[];
    var unavailable = 0;
    for (final path in paths) {
      final file = File(path);
      if (!await file.exists()) {
        unavailable += 1;
        continue;
      }
      final name = p.basename(path);
      items.add(
        PickedLocalMediaItem(
          id: path,
          localPath: path,
          displayName: name,
          size: await file.length(),
          mimeType: guessMimeTypeFromFileName(name),
        ),
      );
    }
    return LocalPickFacadeResult(
      items: List.unmodifiable(items),
      unavailableCount: unavailable,
    );
  }

  /// 弹出「相册 / 文件」二选一（files 页单按钮过渡用；后续换悬浮双入口）。
  Future<LocalPickFacadeResult?> pickWithChooser(BuildContext context) async {
    final choice = await showModalBottomSheet<_PickKind>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined,
                    color: Color(0xFF3D8A5A)),
                title: const Text('从相册选择'),
                subtitle: const Text('图片与视频'),
                onTap: () => Navigator.pop(ctx, _PickKind.media),
              ),
              ListTile(
                leading: const Icon(Icons.folder_open_outlined,
                    color: Color(0xFF3D8A5A)),
                title: const Text('从文件选择'),
                subtitle: const Text('文档、下载目录等任意文件'),
                onTap: () => Navigator.pop(ctx, _PickKind.files),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (choice == null || !context.mounted) return null;
    switch (choice) {
      case _PickKind.media:
        return pickMedia(context);
      case _PickKind.files:
        return pickFiles();
    }
  }
}

enum _PickKind { media, files }
