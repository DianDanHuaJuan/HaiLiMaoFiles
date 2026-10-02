import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// 将本地文件写入系统公共相册（Pictures / Movies / Music）。
class PublicMediaSaver {
  PublicMediaSaver({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('com.diubangwenjian/mediastore');

  final MethodChannel _channel;

  Future<String?> saveFile({
    required String absolutePath,
    required String displayName,
  }) async {
    if (kIsWeb || !Platform.isAndroid) {
      return null;
    }
    final file = File(absolutePath);
    if (!await file.exists()) return null;
    try {
      final uri = await _channel.invokeMethod<String>('saveToGallery', {
        'path': absolutePath,
        'displayName': displayName,
        'mimeType': _guessMime(displayName),
      });
      return (uri == null || uri.isEmpty) ? null : uri;
    } catch (_) {
      return null;
    }
  }

  static String _guessMime(String name) {
    final ext = p.extension(name).toLowerCase();
    return switch (ext) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.gif' => 'image/gif',
      '.webp' => 'image/webp',
      '.heic' => 'image/heic',
      '.mp4' => 'video/mp4',
      '.mkv' => 'video/x-matroska',
      '.mov' => 'video/quicktime',
      '.webm' => 'video/webm',
      '.mp3' => 'audio/mpeg',
      '.m4a' => 'audio/mp4',
      _ => 'application/octet-stream',
    };
  }
}
