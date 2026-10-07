/// NAS REST 路径契约（core 与 features/nas 共用）。
///
/// 依据 doc/01 §五：客户端与 handlers 只依赖本文件，禁止 core → features/nas。
abstract final class NasApiPaths {
  static const files = '/api/v1/files';
  static const filesContent = '/api/v1/files/content';
  static const filesUpload = '/api/v1/files/upload';
  static const filesBatchDelete = '/api/v1/files/batch-delete';
  static const storageVolumes = '/api/v1/storage/volumes';

  static const thumbnail = '/api/v1/thumbnail';
  static const thumbnailsBatch = '/api/v1/thumbnails/batch';

  static const deviceProfile = '/api/v1/device/profile';
  static const dashboard = '/api/v1/dashboard';
  static const backupPreflight = '/api/v1/backup/preflight';
  static const backupExists = '/api/v1/backup/exists';
  static const backupUpload = '/api/v1/backup/upload';
  static const previewHls = '/api/v1/preview/hls';
}

/// 查询参数键（与 handlers 约定一致，避免散落魔法字符串）。
abstract final class NasApiQuery {
  static const rootId = 'rootId';
  static const path = 'path';
  static const name = 'name';
  static const max = 'max';
  static const offset = 'offset';
  static const limit = 'limit';
}
