/// 共享存储常量（决策 #14：默认 Download/diubangfiles，无自动切盘）。
///
/// 目录名仅 ASCII：避免部分机型/MediaStore/跨端路径编码问题。
abstract final class StorageConstants {
  /// 共享根文件夹名（公共 Download 下与应用文档目录下同名）。
  static const folderName = 'diubangfiles';

  /// 对端写入专属目录名（CurrentRoot 下 `inbox/<peerFingerprint>/`）。
  static const inboxFolder = 'inbox';

  /// 设置/概览展示用相对路径文案。
  static const displayPathLabel = 'Download/diubangfiles';

  /// 写入前预留空间（字节）；不足则失败，不自动换根。
  static const reserveBytes = 100 * 1024 * 1024;

  static const kvCurrentRootId = 'storage.current_root_id';
  static const kvRootsJson = 'storage.roots_json';
}
