import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart'
    as permission_handler;

import '../common/app_logger.dart';
import 'storage_volumes.dart';

/// 存储 / 外置卷访问诊断：只读探测，**绝不** [Permission.request]。
///
/// 供 NAS HTTP / FGS 与 UI 共用，理清「已授权仍 500」时权限真实状态与
/// U 盘路径是否可读。
abstract final class StorageAccessDiagnostics {
  /// 打印一轮权限 + 卷枚举 + 外置路径可读性快照。
  static Future<Map<String, Object?>> logSnapshot(String reason) async {
    final snap = await collect(reason: reason);
    AppLogger.log(
      'storage access snapshot',
      scope: 'storage_perm',
      details: snap,
    );
    return snap;
  }

  static Future<Map<String, Object?>> collect({String reason = ''}) async {
    final sdk = await _sdkInt();
    final perms = <String, String>{};
    if (!kIsWeb && Platform.isAndroid) {
      for (final e in <(String, permission_handler.Permission)>[
        ('storage', permission_handler.Permission.storage),
        ('photos', permission_handler.Permission.photos),
        ('videos', permission_handler.Permission.videos),
        ('audio', permission_handler.Permission.audio),
        (
          'manageExternalStorage',
          permission_handler.Permission.manageExternalStorage
        ),
      ]) {
        try {
          perms[e.$1] = (await e.$2.status).toString();
        } catch (err) {
          perms[e.$1] = 'status_error:$err';
        }
      }
    }

    final volumes = <Map<String, Object?>>[];
    var volumeListError = '';
    try {
      final list = await StorageVolumes().list();
      for (final v in list) {
        final probe = await _probePathReadable(v.path);
        volumes.add({
          'path': v.path,
          'description': v.description,
          'isPrimary': v.isPrimary,
          'isRemovable': v.isRemovable,
          'writable': v.writable,
          'state': v.state,
          'dirExists': probe.exists,
          'listOk': probe.listOk,
          'listError': probe.listError,
          'sampleCount': probe.sampleCount,
        });
      }
    } catch (e) {
      volumeListError = '$e';
    }

    return {
      'reason': reason,
      'sdkInt': sdk,
      'platform': Platform.operatingSystem,
      'permissions': perms,
      'volumeCount': volumes.length,
      'volumes': volumes,
      if (volumeListError.isNotEmpty) 'volumeListError': volumeListError,
    };
  }

  static Future<int> _sdkInt() async {
    if (kIsWeb || !Platform.isAndroid) return 0;
    try {
      return (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    } catch (_) {
      return 0;
    }
  }

  static Future<({bool exists, bool listOk, String listError, int sampleCount})>
      _probePathReadable(String path) async {
    if (path.isEmpty) {
      return (exists: false, listOk: false, listError: 'empty_path', sampleCount: 0);
    }
    final dir = Directory(path);
    try {
      final exists = await dir.exists();
      if (!exists) {
        return (
          exists: false,
          listOk: false,
          listError: 'not_exists',
          sampleCount: 0,
        );
      }
      var n = 0;
      await for (final _ in dir.list(followLinks: false).take(5)) {
        n++;
      }
      return (exists: true, listOk: true, listError: '', sampleCount: n);
    } catch (e) {
      return (
        exists: true,
        listOk: false,
        listError: '$e',
        sampleCount: 0,
      );
    }
  }
}
