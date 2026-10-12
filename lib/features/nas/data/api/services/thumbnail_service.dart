import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// 缩略图：图片在 isolate 缩放；视频优先 Android loadThumbnail 桥。
class ThumbnailService {
  ThumbnailService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.diubangwenjian/thumbnail');

  final MethodChannel _channel;

  static const _imageExt = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.bmp',
    '.heic',
  };
  static const _videoExt = {
    '.mp4',
    '.mkv',
    '.webm',
    '.mov',
    '.3gp',
    '.avi',
  };

  Future<Uint8List?> thumbnailFor(File file, {int maxPx = 256}) async {
    final ext = p.extension(file.path).toLowerCase();
    if (_imageExt.contains(ext)) {
      return _imageThumb(file, maxPx);
    }
    if (_videoExt.contains(ext)) {
      return _videoThumb(file, maxPx);
    }
    return null;
  }

  Future<Uint8List?> _imageThumb(File file, int maxPx) async {
    try {
      return await compute(_imageThumbIsolate, (file.path, maxPx));
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _videoThumb(File file, int maxPx) async {
    try {
      final raw = await _channel.invokeMethod<List<int>>('loadThumbnail', {
        'path': file.path,
        'maxPx': maxPx,
      });
      if (raw == null || raw.isEmpty) return null;
      return Uint8List.fromList(raw);
    } catch (_) {
      return null;
    }
  }
}

/// UI isolate 外解码，避免网格滚动时主线程尖峰。
Uint8List? _imageThumbIsolate((String path, int maxPx) args) {
  try {
    final file = File(args.$1);
    final raw = file.readAsBytesSync();
    final decoded = img.decodeImage(raw);
    if (decoded == null) return null;
    final maxPx = args.$2;
    final resized = img.copyResize(
      decoded,
      width: decoded.width >= decoded.height ? maxPx : null,
      height: decoded.height > decoded.width ? maxPx : null,
    );
    return Uint8List.fromList(img.encodeJpg(resized, quality: 82));
  } catch (_) {
    return null;
  }
}
