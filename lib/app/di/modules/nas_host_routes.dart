import 'dart:io';

import '../../../core/common/app_logger.dart';
import '../../../core/host/http_host_service.dart';
import '../../../core/identity/device_identity_service.dart';
import '../../../core/storage/backup_receive_service.dart';
import '../../../core/storage/inbox_catalog_service.dart';
import '../../../core/storage/local_system_stats.dart';
import '../../../core/storage/media_library_service.dart';
import '../../../core/storage/share_reader.dart';
import '../../../core/storage/storage_constants.dart';
import '../../../core/storage/storage_root_store.dart';
import '../../../features/nas/data/api/handlers/backup_handlers.dart';
import '../../../features/nas/data/api/handlers/dashboard_handlers.dart';
import '../../../features/nas/data/api/handlers/file_list_handler.dart';
import '../../../features/nas/data/api/handlers/media_and_mgmt_handlers.dart';
import '../../../features/nas/data/api/services/dashboard_payload_builder.dart';
import '../../../features/nas/data/api/services/thumbnail_service.dart';
import '../../../features/nas/data/api/services/video_hls_session_service.dart';
import '../../../features/nas/data/nas_share_scope.dart';
import '../../../features/nas/data/share_path_resolver.dart';
import '../../../features/nas/data/webdav/handlers/propfind_handler.dart';

/// NAS 域路由装配（doc/01 §七 期 D · registerNas）。
///
/// 从 [ServiceLocator] 抽出，便于按域浏览；开关关时仍由 nas_route_guard 返回 503。
void mountNasHostRoutes({
  required Router router,
  required ShareReader shareReader,
  required SharePathResolver sharePathResolver,
  required ThumbnailService thumbnailService,
  required MediaLibraryService mediaLibrary,
  required InboxCatalogService inboxCatalog,
  required BackupReceiveService backupReceive,
  required DashboardPayloadBuilder dashboardBuilder,
  required DeviceIdentityService deviceIdentity,
  required StorageRootStore storageRootStore,
  required NasShareScope shareScope,
  required bool Function() isNasEnabled,
}) {
  final hls = VideoHlsSessionService(
    resolver: ({required String rootId, required String relativePath}) {
      if (shareScope.isCustom) {
        final file = shareScope.resolveFile(relativePath);
        if (file == null || !shareScope.allows(file.path)) {
          return Future<File?>.value(null);
        }
        return Future<File?>.value(file);
      }
      return sharePathResolver.resolveFile(
        rootId: rootId,
        relativePath: relativePath,
      );
    },
    ffmpeg: FfmpegLocator(),
  );

  Future<({String fileName, String rootId})> receivePeerFile({
    required String preferredFileName,
    required List<int> bytes,
    required String peerFingerprint,
  }) async {
    final r = await inboxCatalog.receiveFile(
      peerFingerprint: peerFingerprint,
      preferredFileName: preferredFileName,
      bytes: bytes,
    );
    return (fileName: r.fileName, rootId: r.rootId);
  }

  router.get(
    StorageVolumesHandler.path,
    StorageVolumesHandler(shareScope: shareScope).handler,
  );
  router.get(
    FileListHandler.path,
    FileListHandler(
      shareReader: shareReader,
      resolver: sharePathResolver,
      mediaLibrary: mediaLibrary,
      shareScope: shareScope,
    ).handler,
  );
  router.get(
    FileContentHandler.path,
    FileContentHandler(
      resolver: sharePathResolver,
      mediaLibrary: mediaLibrary,
      shareScope: shareScope,
    ).handler,
  );
  router.put(
    FileUploadHandler.path,
    FileUploadHandler(
      resolver: sharePathResolver,
      writeBytes: receivePeerFile,
    ).handler,
  );
  router.get(
    ThumbnailHandler.path,
    ThumbnailHandler(
      resolver: sharePathResolver,
      thumbnails: thumbnailService,
      mediaLibrary: mediaLibrary,
      shareScope: shareScope,
    ).handler,
  );
  router.post(
    BatchThumbnailHandler.path,
    BatchThumbnailHandler(
      resolver: sharePathResolver,
      thumbnails: thumbnailService,
      mediaLibrary: mediaLibrary,
      shareScope: shareScope,
    ).handler,
  );
  router.post(
    BatchDeleteHandler.path,
    BatchDeleteHandler(
      shareReader: shareReader,
      mediaLibrary: mediaLibrary,
      shareScope: shareScope,
    ).handler,
  );
  router.get(
    DeviceProfileHandler.path,
    DeviceProfileHandler(
      identityFingerprint: () async =>
          (await deviceIdentity.identity).fingerprint,
      deviceName: () async => (await deviceIdentity.identity).deviceName,
      model: () async => (await deviceIdentity.identity).model,
      nasEnabled: isNasEnabled,
      shareDisplayName: () async =>
          (await storageRootStore.ensureCurrent()).displayName,
    ).handler,
  );
  router.get(
    DashboardHandler.path,
    DashboardHandler(builder: dashboardBuilder).handler,
  );
  router.post(
    BackupPreflightHandler.path,
    BackupPreflightHandler(
      freeBytesForCurrentRoot: () async {
        final stats = await LocalSystemStatsSource().read();
        return stats.storageAvailBytes > 0 ? stats.storageAvailBytes : null;
      },
      reserveBytes: StorageConstants.reserveBytes,
    ).handler,
  );
  router.post(
    BackupExistsHandler.path,
    BackupExistsHandler(receive: backupReceive).handler,
  );
  router.put(
    BackupUploadHandler.path,
    BackupUploadHandler(receive: backupReceive).handler,
  );
  router.get(
    PreviewHlsHandler.path,
    PreviewHlsHandler(sessionService: hls).handler,
  );

  router.add(
    'PROPFIND',
    davRootPath,
    PropfindHandler(shareReader: shareReader, shareScope: shareScope).handler,
  );
  router.get(
    davRootPath,
    DavGetHandler(resolver: sharePathResolver, shareScope: shareScope).handler,
    prefix: true,
  );
  router.add(
    'HEAD',
    davRootPath,
    DavGetHandler(resolver: sharePathResolver, shareScope: shareScope).handler,
    prefix: true,
  );
  router.put(
    davRootPath,
    DavPutHandler(receiveFile: receivePeerFile).handler,
    prefix: true,
  );
  router.add(
    'DELETE',
    davRootPath,
    DavDeleteHandler(resolver: sharePathResolver, shareScope: shareScope).handler,
    prefix: true,
  );
  router.add(
    'MKCOL',
    davRootPath,
    DavMkcolHandler(resolver: sharePathResolver).handler,
    prefix: true,
  );

  AppLogger.log('nas stack mounted (guarded)', scope: 'boot');
}
