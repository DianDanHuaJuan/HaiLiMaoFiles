import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 在系统文件管理器 / 资源管理器中打开 [absolutePath] 目录。
Future<bool> openStorageFolder(String absolutePath) async {
  final path = absolutePath.trim();
  if (path.isEmpty) return false;
  final dir = Directory(path);
  if (!await dir.exists()) return false;

  if (!kIsWeb && Platform.isWindows) {
    final winPath = dir.path.replaceAll('/', '\\');
    await Process.start('explorer', [winPath]);
    return true;
  }

  if (!kIsWeb && Platform.isAndroid) {
    try {
      final ok = await const MethodChannel('com.hailimaofiles/open_folder')
          .invokeMethod<bool>('openFolder', {'path': dir.path});
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  return false;
}
