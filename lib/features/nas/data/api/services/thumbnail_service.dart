import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../../../../core/debug/thumb_diag_log.dart';

/// 缩略图：图片优先 Android 原生按 maxPx 采样；失败再 isolate + Dart decode。
/// 视频走同一 ThumbnailBridge。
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
    if (Platform.isAndroid) {
      final native = await _nativeThumb(file, maxPx);
      if (native != null && native.isNotEmpty) {
        if (ThumbDiagLog.enabled) {
          ThumbDiagLog.log('TS_NATIVE_OK', {
            'path': file.path,
            'bytes': native.length,
            'maxPx': maxPx,
          });
        }
        return native;
      }
      if (ThumbDiagLog.enabled) {
        ThumbDiagLog.log('TS_NATIVE_MISS', {
          'path': file.path,
          'maxPx': maxPx,
        });
      }
    }
    try {
      final dart = await compute(_imageThumbIsolate, (file.path, maxPx));
      if (ThumbDiagLog.enabled) {
        ThumbDiagLog.log('TS_DART_FALLBACK', {
          'path': file.path,
          'bytes': dart?.length ?? 0,
          'ok': dart != null && dart.isNotEmpty,
        });
      }
      return dart;
    } catch (e) {
      if (ThumbDiagLog.enabled) {
        ThumbDiagLog.log('TS_DART_FAIL', {
          'path': file.path,
          'error': '$e',
        });
      }
      return null;
    }
  }

  Future<Uint8List?> _videoThumb(File file, int maxPx) async {
    final bytes = await _nativeThumb(file, maxPx);
    if (ThumbDiagLog.enabled) {
      ThumbDiagLog.log('TS_VIDEO', {
        'path': file.path,
        'bytes': bytes?.length ?? 0,
        'ok': bytes != null && bytes.isNotEmpty,
      });
    }
    return bytes;
  }

  Future<Uint8List?> _nativeThumb(File file, int maxPx) async {
    try {
      final raw = await _channel.invokeMethod<List<int>>('loadThumbnail', {
        'path': file.path,
        'maxPx': maxPx,
      });
      if (raw == null || raw.isEmpty) return null;
      return Uint8List.fromList(raw);
    } catch (e) {
      if (ThumbDiagLog.enabled) {
        ThumbDiagLog.log('TS_NATIVE_ERR', {
          'path': file.path,
          'error': '$e',
        });
      }
      return null;
    }
  }
}

/// UI isolate 外解码（原生失败时的回退）；仍会整文件读入，仅作兜底。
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
