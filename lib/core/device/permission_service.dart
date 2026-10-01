import 'package:permission_handler/permission_handler.dart'
    as permission_handler;

/// 本机权限申请/检查（阶段 A：上传主路径不依赖 MANAGE_EXTERNAL_STORAGE）。
class PermissionService {
  Future<bool> requestStoragePermission() async {
    final status = await permission_handler.Permission.storage.request();
    return status.isGranted;
  }

  Future<bool> requestPhotosPermission() async {
    final status = await permission_handler.Permission.photos.request();
    return status.isGranted || status.isLimited;
  }

  Future<bool> requestVideosPermission() async {
    final status = await permission_handler.Permission.videos.request();
    return status.isGranted || status.isLimited;
  }

  Future<bool> requestCameraPermission() async {
    final status = await permission_handler.Permission.camera.request();
    return status.isGranted;
  }

  Future<bool> requestNotificationPermission() async {
    final status = await permission_handler.Permission.notification.request();
    return status.isGranted;
  }

  Future<bool> checkStoragePermission() async {
    final status = await permission_handler.Permission.storage.status;
    return status.isGranted;
  }

  Future<bool> checkCameraPermission() async {
    final status = await permission_handler.Permission.camera.status;
    return status.isGranted;
  }

  Future<void> openAppSettings() async {
    await permission_handler.openAppSettings();
  }

  Future<
      Map<permission_handler.Permission, permission_handler.PermissionStatus>>
      requestMultiplePermissions(
    List<permission_handler.Permission> permissions,
  ) async {
    return permissions.request();
  }
}
