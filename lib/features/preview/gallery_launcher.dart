import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/file_provider/file_entry.dart';
import 'presentation/pages/gallery_page.dart';

/// Preview 模块对外唯一打开入口（doc/01 期 B / E2）。
///
/// `features/devices` 等只应 import 本文件，勿直接依赖 [GalleryPage] 实现细节。
Future<void> openGalleryPreview({
  required BuildContext context,
  required List<FileEntry> mediaFiles,
  required FileEntry current,
  required bool isSelf,
  String? peerFingerprint,
  Map<String, Uint8List> thumbnails = const {},
}) async {
  if (mediaFiles.isEmpty) return;
  var initialIndex = mediaFiles.indexWhere(
    (e) =>
        e.rootId == current.rootId && e.relativePath == current.relativePath,
  );
  if (initialIndex < 0) initialIndex = 0;

  if (!context.mounted) return;
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  if (!context.mounted) return;
  try {
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        opaque: true,
        barrierColor: Colors.black,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (context, animation, secondaryAnimation) => GalleryPage(
          mediaFiles: mediaFiles,
          initialIndex: initialIndex,
          isSelf: isSelf,
          peerFingerprint: peerFingerprint,
          thumbnails: thumbnails,
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
            child: child,
          );
        },
      ),
    );
  } finally {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
}
