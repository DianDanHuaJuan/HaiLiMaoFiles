import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'mime_types.dart';
import 'storage_path_policy.dart';

/// 写入后通知系统 MediaStore 收录，便于本机相册看到专属目录中的媒体。
///
/// 外置 OTG 路径按定案**禁止**入库。
class MediaScanner {
  MediaScanner({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('com.hailimaofiles/mediastore');

  final MethodChannel _channel;

  Future<void> scanPath(String absolutePath) async {
    if (absolutePath.isEmpty) return;
    if (kIsWeb || !Platform.isAndroid) return;
    if (!await shouldScanIntoMediaStore(absolutePath)) return;
    try {
      final file = File(absolutePath);
      if (!await file.exists() || await file.length() <= 0) return;
      final mime = MimeTypes.fromFileName(absolutePath);
      await _channel.invokeMethod<void>('scanPath', {
        'path': absolutePath,
        'mimeType': ?mime,
      });
    } catch (_) {
      // 扫描失败不阻断写入成功。
    }
  }

  /// 写入系统公共 Pictures（[subdir] 为空则直接 Pictures/，不套子目录）。
  Future<bool> saveImageToPublicPictures({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'image/jpeg',
    String subdir = '',
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    if (fileName.isEmpty || bytes.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('saveImageToPublic', {
        'fileName': fileName,
        'bytes': bytes,
        'mimeType': mimeType,
        'subdir': subdir,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}
