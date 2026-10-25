import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../common/app_logger.dart';
import 'mime_types.dart';
import 'storage_path_policy.dart';

/// 写入后通知系统 MediaStore 收录，便于本机相册看到专属目录中的媒体。
///
/// 外置 OTG 路径按定案**禁止**入库。
class MediaScanner {
  MediaScanner({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('com.diubangwenjian/mediastore');

  final MethodChannel _channel;

  Future<void> scanPath(String absolutePath) async {
    if (absolutePath.isEmpty) return;
    if (kIsWeb || !Platform.isAndroid) return;
    if (!await shouldScanIntoMediaStore(absolutePath)) {
      AppLogger.log(
        'MediaScanner skip removable path',
        scope: 'storage',
        details: {'path': absolutePath},
      );
      return;
    }
    try {
      final file = File(absolutePath);
      if (!await file.exists() || await file.length() <= 0) {
        AppLogger.log(
          'MediaScanner skip empty file',
          scope: 'storage',
          details: {'path': absolutePath},
        );
        return;
      }
      final mime = MimeTypes.fromFileName(absolutePath);
      await _channel.invokeMethod<void>('scanPath', {
        'path': absolutePath,
        'mimeType': ?mime,
      });
    } catch (_) {
      // 扫描失败不阻断写入成功。
    }
  }
}
