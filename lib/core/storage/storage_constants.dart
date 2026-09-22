/// 共享存储常量（决策 #14 / doc/08：默认 Documents/铥棒共享，无自动切盘）。
abstract final class StorageConstants {
  /// 共享根文件夹名（公共 Documents 下与应用文档目录下同名）。
  static const folderName = '铥棒共享';

  /// 设置/概览展示用相对路径文案（定案）。
  static const displayPathLabel = 'Documents/铥棒共享';

  /// 写入前预留空间（字节）；不足则失败，不自动换根。
  static const reserveBytes = 100 * 1024 * 1024;

  static const kvCurrentRootId = 'storage.current_root_id';
  static const kvRootsJson = 'storage.roots_json';
}
