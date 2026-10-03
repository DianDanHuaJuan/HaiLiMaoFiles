import 'package:flutter/foundation.dart';

import '../../../core/file_provider/file_entry.dart';

/// 文件浏览对外编排面（doc/01 §七 期 C）。
///
/// Page 只渲染；视口缩略图、预览打开、传输入队经 Cubit 实现本契约，
/// 禁止 Page 直调 [FileThumbnailLoader] / MediaStore / PeerApi。
abstract class FileBrowseFacade {
  /// 网格缩略图缓存变更通知（驱动 tile 重绘）。
  Listenable get thumbCacheListenable;

  /// 视口可见区间请求缩略图（对齐 L0 队列）。
  void requestVisibleThumbs({
    required List<FileEntry> entries,
    required int firstIndex,
    required int lastIndex,
  });

  /// 只读 LRU，禁止 per-tile 拉网。
  Uint8List? peekThumb(FileEntry entry);

  /// 仅 seed 当前格已缓存缩略图，禁止整库预拉。
  Map<String, Uint8List> seedThumbnailsFor(FileEntry entry);
}
