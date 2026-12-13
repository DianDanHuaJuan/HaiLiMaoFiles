import 'backup_category.dart';

/// 正式接收/下载落点约定。
///
/// - 媒体墙 / 单文件无目标目录：共享根下四分类 `图片|视频|文档|其他`
/// - 目录树「下载文件夹」：`下载/<文件夹名>/…` 保留相对结构
/// 预览/查看原图/聊天气泡缩略图仍走应用缓存，不经本类。
abstract final class ShareReceivePaths {
  /// 整夹下载在共享根下的顶层目录名。
  static const folderDownloadRoot = '下载';

  /// 按 MIME / 文件名归入四分类。
  static BackupCategory categoryFor({
    String? mimeType,
    required String fileName,
  }) =>
      BackupCategory.fromMimeOrName(mimeType: mimeType, fileName: fileName);

  /// [ShareWriter.relativeDir]：`图片` / `视频` / `文档` / `其他`。
  static String relativeDirFor({
    String? mimeType,
    required String fileName,
  }) =>
      categoryFor(mimeType: mimeType, fileName: fileName).folderName;

  /// 整夹下载时某文件的本机相对目录（posix，不含文件名）。
  ///
  /// [relativeParentUnderFolder] 为文件相对「被下载文件夹」的父路径，
  /// 例如下载 `相册` 内 `2024/a.jpg` 时传 `2024`；文件在夹根下时传空。
  static String folderDownloadRelativeDir({
    required String folderName,
    String relativeParentUnderFolder = '',
  }) {
    final safeFolder = folderName
        .trim()
        .replaceAll('\\', '/')
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .join('_');
    final base = safeFolder.isEmpty ? 'folder' : safeFolder;
    final under = relativeParentUnderFolder.replaceAll('\\', '/').trim();
    if (under.isEmpty || under == '.') {
      return '$folderDownloadRoot/$base';
    }
    final parts = under
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    if (parts.isEmpty) return '$folderDownloadRoot/$base';
    return '$folderDownloadRoot/$base/${parts.join('/')}';
  }
}
