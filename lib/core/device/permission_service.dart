import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart'
    as permission_handler;

import '../common/app_logger.dart';
import '../common/key_value_store.dart';
import '../storage/storage_access_diagnostics.dart';
import '../tv/tv_ui.dart';

/// 本机权限申请/检查。
///
/// **硬约束**：NAS HTTP / FGS Isolate **禁止**调用本类的 `request*`（无 Activity
/// 会 PlatformException）。后台只允许 [StorageAccessDiagnostics] / `Permission.status`。
class PermissionService {
  static const _notifChannel =
      MethodChannel('com.hailimaofiles/notification_permission');

  /// 首次冷启动是否已自动弹过存储权限（含 MES）；避免每次打开都跳系统设置页。
  static const storageFirstLaunchPromptedKey = 'storage_first_launch_prompted';

  int? _androidSdkCache;
  bool _firstLaunchPromptStarted = false;

  Future<bool> requestStoragePermission() async {
    final status = await permission_handler.Permission.storage.request();
    AppLogger.log(
      'request storage',
      scope: 'storage_perm',
      details: {'status': '$status'},
    );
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

  /// 首次打开 APP 时申请存储（媒体 + storage + MES）。
  ///
  /// **必须在有 Activity 的 UI 线程**调用；仅 Android；每个安装生命周期自动弹一次。
  /// 设置页 / NAS 开启 / 目录树仍可再次 [requestAllStorageForNas]。
  Future<void> ensurePromptedOnFirstLaunch(KeyValueStore kv) async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (_firstLaunchPromptStarted) return;
    if (kv.getBool(storageFirstLaunchPromptedKey) == true) return;
    _firstLaunchPromptStarted = true;

    // TV / Leanback：系统设置页与「所有文件访问」弹窗体验差且易拖死首帧，跳过。
    if (TvUi.isTv) {
      await kv.setBool(storageFirstLaunchPromptedKey, true);
      AppLogger.log(
        'first-launch storage skipped on TV',
        scope: 'storage_perm',
      );
      return;
    }

    AppLogger.log('first-launch storage prompt begin', scope: 'storage_perm');
    try {
      if (await _hasFilesAccessAlready()) {
        await kv.setBool(storageFirstLaunchPromptedKey, true);
        AppLogger.log(
          'first-launch storage already granted, skip request',
          scope: 'storage_perm',
        );
        return;
      }
      // 先落标记，避免并发/杀进程重入导致反复跳「所有文件访问」设置页。
      await kv.setBool(storageFirstLaunchPromptedKey, true);
      final result = await requestAllStorageForNas();
      await StorageAccessDiagnostics.logSnapshot('after_first_launch_storage');
      AppLogger.log(
        'first-launch storage prompt done',
        scope: 'storage_perm',
        details: {
          'filesAccessOk': result.filesAccessOk,
          'mediaOk': result.mediaOk,
          'manageExternalOk': result.manageExternalOk,
          'sdkInt': result.sdkInt,
        },
      );
    } catch (e, st) {
      AppLogger.log(
        'first-launch storage prompt failed',
        scope: 'storage_perm',
        error: e,
        stackTrace: st,
      );
    }
  }

  Future<bool> _hasFilesAccessAlready() async {
    final sdk = await androidSdkInt();
    if (sdk >= 30) {
      final status =
          await permission_handler.Permission.manageExternalStorage.status;
      return status.isGranted;
    }
    final status = await permission_handler.Permission.storage.status;
    return status.isGranted;
  }

  /// NAS 开启门禁：通知 + 文件访问。**必须在有 Activity 的 UI 调用**。
  Future<bool> requestNasEnableGates() async {
    AppLogger.log('NAS enable gates begin', scope: 'storage_perm');
    if (!await _ensureNotificationGranted()) {
      AppLogger.log(
        'NAS enable gates fail: notification',
        scope: 'storage_perm',
      );
      return false;
    }
    final storage = await requestAllStorageForNas();
    await StorageAccessDiagnostics.logSnapshot('after_nas_enable_gates');
    AppLogger.log(
      'NAS enable gates done',
      scope: 'storage_perm',
      details: {
        'filesAccessOk': storage.filesAccessOk,
        'mediaOk': storage.mediaOk,
        'manageExternalOk': storage.manageExternalOk,
        'sdkInt': storage.sdkInt,
      },
    );
    return storage.filesAccessOk;
  }

  Future<bool> _ensureNotificationGranted() async {
    if (await checkNotificationPermission()) return true;
    return requestNotificationPermission();
  }

  Future<int> androidSdkInt() async {
    if (_androidSdkCache != null) return _androidSdkCache!;
    if (kIsWeb || !Platform.isAndroid) return 0;
    final info = await DeviceInfoPlugin().androidInfo;
    return _androidSdkCache = info.version.sdkInt;
  }

  /// NAS 开启前申请存储（**仅 UI 线程**）。
  ///
  /// - API &lt; 33：只申请 [Permission.storage]（photos/videos 映射不到 READ_MEDIA_*）。
  /// - API ≥ 33：photos + videos + storage。
  /// - API ≥ 30：再申请 manageExternalStorage。
  /// - API &lt; 30：不申请 MES；[NasStoragePermissionResult.filesAccessOk] 以 storage 为准。
  Future<NasStoragePermissionResult> requestAllStorageForNas() async {
    final sdk = await androidSdkInt();
    var photos = false;
    var videos = false;
    var storageGranted = false;

    if (!kIsWeb && Platform.isAndroid) {
      final toRequest = <permission_handler.Permission>[
        if (sdk >= 33) ...[
          permission_handler.Permission.photos,
          permission_handler.Permission.videos,
        ],
        permission_handler.Permission.storage,
      ];
      AppLogger.log(
        'requestAllStorageForNas request',
        scope: 'storage_perm',
        details: {
          'sdkInt': sdk,
          'permissions': [for (final p in toRequest) p.toString()],
        },
      );
      final Map<permission_handler.Permission,
          permission_handler.PermissionStatus> results;
      try {
        results = await requestMultiplePermissions(toRequest);
      } catch (e, st) {
        AppLogger.log(
          'requestAllStorageForNas request threw',
          scope: 'storage_perm',
          error: e,
          stackTrace: st,
          details: {'sdkInt': sdk},
        );
        rethrow;
      }
      final photoStatus = results[permission_handler.Permission.photos];
      final videoStatus = results[permission_handler.Permission.videos];
      final storageStatus = results[permission_handler.Permission.storage];
      photos = photoStatus?.isGranted == true || photoStatus?.isLimited == true;
      videos = videoStatus?.isGranted == true || videoStatus?.isLimited == true;
      storageGranted = storageStatus?.isGranted == true;
      if (sdk < 33 && storageGranted) {
        photos = true;
        videos = true;
      }
      AppLogger.log(
        'requestAllStorageForNas media/storage result',
        scope: 'storage_perm',
        details: {
          'sdkInt': sdk,
          'photos': '$photoStatus→$photos',
          'videos': '$videoStatus→$videos',
          'storage': '$storageStatus→$storageGranted',
        },
      );
    } else {
      photos = await requestPhotosPermission();
      videos = await requestVideosPermission();
      storageGranted = await requestStoragePermission();
    }

    var manageGranted = true;
    if (!kIsWeb && Platform.isAndroid && sdk >= 30) {
      final manage = permission_handler.Permission.manageExternalStorage;
      final before = await manage.status;
      AppLogger.log(
        'MES status before request',
        scope: 'storage_perm',
        details: {'status': '$before', 'sdkInt': sdk},
      );
      if (!before.isGranted) {
        try {
          final after = await manage.request();
          manageGranted = after.isGranted;
          AppLogger.log(
            'MES request result',
            scope: 'storage_perm',
            details: {'status': '$after', 'granted': manageGranted},
          );
        } catch (e, st) {
          manageGranted = false;
          AppLogger.log(
            'MES request threw (often: no Activity)',
            scope: 'storage_perm',
            error: e,
            stackTrace: st,
          );
        }
      }
    } else if (!kIsWeb && Platform.isAndroid) {
      AppLogger.log(
        'skip MES request (sdk<30)',
        scope: 'storage_perm',
        details: {'sdkInt': sdk},
      );
    }

    final filesAccessOk = !Platform.isAndroid
        ? true
        : sdk >= 30
            ? manageGranted
            : storageGranted;

    final result = NasStoragePermissionResult(
      mediaOk: photos || videos || (sdk < 33 && storageGranted),
      manageExternalOk: manageGranted,
      filesAccessOk: filesAccessOk,
      sdkInt: sdk,
      storageGranted: storageGranted,
    );
    AppLogger.log(
      'requestAllStorageForNas summary',
      scope: 'storage_perm',
      details: {
        'sdkInt': sdk,
        'filesAccessOk': filesAccessOk,
        'mediaOk': result.mediaOk,
        'manageExternalOk': manageGranted,
        'storageGranted': storageGranted,
      },
    );
    return result;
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
    this.sdkInt = 0,
    this.storageGranted = false,
  });

  final bool mediaOk;
  final bool manageExternalOk;

  /// NAS 开启所需的文件访问门禁是否已满足。
  final bool filesAccessOk;
  final int sdkInt;
  final bool storageGranted;
}
