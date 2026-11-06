import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart'
    as permission_handler;

/// 本机权限申请/检查（阶段 A：上传主路径不依赖 MANAGE_EXTERNAL_STORAGE）。
class PermissionService {
  static const _notifChannel =
      MethodChannel('com.diubangwenjian/notification_permission');

  int? _androidSdkCache;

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

  /// 安卓 13+：经 Activity 申请 POST_NOTIFICATIONS（系统弹窗）。
  Future<bool> requestNotificationPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final granted =
          await _notifChannel.invokeMethod<bool>('request') ?? false;
      return granted;
    } on MissingPluginException {
      final status =
          await permission_handler.Permission.notification.request();
      return status.isGranted;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> checkNotificationPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await _notifChannel.invokeMethod<bool>('isGranted') ?? false;
    } on MissingPluginException {
      final status = await permission_handler.Permission.notification.status;
      return status.isGranted;
    } on PlatformException {
      return false;
    }
  }

  /// NAS 开启门禁：通知 + 全部文件访问（Android 11+）/ 传统存储（更低版本）。
  ///
  /// 任一门禁未通过返回 false；调用方应保持 NAS 关闭。
  Future<bool> requestNasEnableGates() async {
    if (!await _ensureNotificationGranted()) return false;
    final storage = await requestAllStorageForNas();
    return storage.filesAccessOk;
  }

  Future<bool> _ensureNotificationGranted() async {
    if (await checkNotificationPermission()) return true;
    return requestNotificationPermission();
  }

  Future<int> _androidSdkInt() async {
    if (_androidSdkCache != null) return _androidSdkCache!;
    if (kIsWeb || !Platform.isAndroid) return 0;
    final info = await DeviceInfoPlugin().androidInfo;
    return _androidSdkCache = info.version.sdkInt;
  }

  /// NAS 开启前申请媒体 + 全部文件访问。
  Future<NasStoragePermissionResult> requestAllStorageForNas() async {
    // 合并申请，减少多次系统弹窗被后续流程打断的概率。
    var photos = false;
    var videos = false;
    var storageGranted = false;
    if (!kIsWeb && Platform.isAndroid) {
      final results = await requestMultiplePermissions([
        permission_handler.Permission.photos,
        permission_handler.Permission.videos,
        permission_handler.Permission.storage,
      ]);
      final photoStatus = results[permission_handler.Permission.photos];
      final videoStatus = results[permission_handler.Permission.videos];
      final storageStatus = results[permission_handler.Permission.storage];
      photos = photoStatus?.isGranted == true || photoStatus?.isLimited == true;
      videos = videoStatus?.isGranted == true || videoStatus?.isLimited == true;
      storageGranted = storageStatus?.isGranted == true;
    } else {
      photos = await requestPhotosPermission();
      videos = await requestVideosPermission();
      storageGranted = await requestStoragePermission();
    }

    var manageGranted = true;
    if (!kIsWeb && Platform.isAndroid) {
      final manage = permission_handler.Permission.manageExternalStorage;
      final status = await manage.status;
      if (!status.isGranted) {
        final after = await manage.request();
        manageGranted = after.isGranted;
      } else {
        manageGranted = true;
      }
    }

    final sdk = await _androidSdkInt();
    // Android 11+：必须以「全部文件访问」为准；更低版本以传统存储/媒体权限为准。
    final filesAccessOk = !Platform.isAndroid
        ? true
        : sdk >= 30
            ? manageGranted
            : (storageGranted || photos || videos);

    return NasStoragePermissionResult(
      mediaOk: photos || videos,
      manageExternalOk: manageGranted,
      filesAccessOk: filesAccessOk,
    );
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

class NasStoragePermissionResult {
  const NasStoragePermissionResult({
    required this.mediaOk,
    required this.manageExternalOk,
    required this.filesAccessOk,
  });

  final bool mediaOk;
  final bool manageExternalOk;

  /// NAS 开启所需的文件访问门禁是否已满足。
  final bool filesAccessOk;
}
