import 'dart:io';

import 'package:path/path.dart' as p;

/// 查找本机 ffmpeg（不打包；无则 HLS 走 direct）。
class FfmpegLocator {
  FfmpegLocator({this.extraCandidates = const []});

  final List<String> extraCandidates;

  String? _cached;

  Future<String?> locate() async {
    if (_cached != null) return _cached;
    final candidates = <String>[
      ...extraCandidates,
      'ffmpeg',
      if (Platform.isWindows) r'C:\ffmpeg\bin\ffmpeg.exe',
      if (Platform.isAndroid) '/data/local/tmp/ffmpeg',
      if (Platform.isLinux || Platform.isMacOS) '/usr/bin/ffmpeg',
      if (Platform.isLinux || Platform.isMacOS) '/usr/local/bin/ffmpeg',
    ];
    for (final c in candidates) {
      try {
        final result = await Process.run(c, ['-version']);
        if (result.exitCode == 0) {
          _cached = c;
          return c;
        }
      } catch (_) {}
    }
    return null;
  }
}

/// 视频预览会话：有 ffmpeg 时可生成 HLS；否则返回 direct 拉原件。
class VideoHlsSessionService {
  VideoHlsSessionService({
    required this.resolver,
    required this.ffmpeg,
    Directory? workDir,
  }) : _workDir = workDir;

  final Future<File?> Function({
    required String rootId,
    required String relativePath,
  }) resolver;
  final FfmpegLocator ffmpeg;
  final Directory? _workDir;

  Future<Map<String, dynamic>> resolve({
    required String rootId,
    required String fileName,
  }) async {
    final file = await resolver(rootId: rootId, relativePath: fileName);
    if (file == null || !await file.exists()) {
      return {'ok': false, 'error': 'file not found'};
    }
    final bin = await ffmpeg.locate();
    if (bin == null) {
      return {
        'ok': true,
        'mode': 'direct',
        'contentPath':
            '/api/v1/files/content?rootId=${Uri.encodeQueryComponent(rootId)}&name=${Uri.encodeQueryComponent(fileName)}',
        'mimeHint': _mimeHint(fileName),
      };
    }

    // 轻量：尝试一次性转码到工作目录 m3u8（失败则回退 direct）
    try {
      final base = _workDir ??
          Directory(p.join(Directory.systemTemp.path, 'diubang_hls'));
      await base.create(recursive: true);
      final sessionId =
          '${rootId.hashCode}_${fileName.hashCode}_${await file.length()}';
      final outDir = Directory(p.join(base.path, sessionId));
      final playlist = File(p.join(outDir.path, 'index.m3u8'));
      if (!await playlist.exists()) {
        await outDir.create(recursive: true);
        final result = await Process.run(bin, [
          '-y',
          '-i',
          file.path,
          '-c:v',
          'libx264',
          '-profile:v',
          'baseline',
          '-level',
          '3.0',
          '-vf',
          'scale=-2:720',
          '-c:a',
          'aac',
          '-f',
          'hls',
          '-hls_time',
          '4',
          '-hls_list_size',
          '0',
          playlist.path,
        ]);
        if (result.exitCode != 0 || !await playlist.exists()) {
          return {
            'ok': true,
            'mode': 'direct',
            'contentPath':
                '/api/v1/files/content?rootId=${Uri.encodeQueryComponent(rootId)}&name=${Uri.encodeQueryComponent(fileName)}',
            'mimeHint': _mimeHint(fileName),
            'ffmpegNote': 'transcode failed, fallback direct',
          };
        }
      }
      return {
        'ok': true,
        'mode': 'hls',
        'sessionId': sessionId,
        'playlistPath': playlist.path,
        // 客户端本阶段仍可用 direct；HLS 文件面阶段 4 再挂静态目录
        'contentPath':
            '/api/v1/files/content?rootId=${Uri.encodeQueryComponent(rootId)}&name=${Uri.encodeQueryComponent(fileName)}',
      };
    } catch (_) {
      return {
        'ok': true,
        'mode': 'direct',
        'contentPath':
            '/api/v1/files/content?rootId=${Uri.encodeQueryComponent(rootId)}&name=${Uri.encodeQueryComponent(fileName)}',
        'mimeHint': _mimeHint(fileName),
      };
    }
  }

  String _mimeHint(String name) {
    final ext = p.extension(name).toLowerCase();
    switch (ext) {
      case '.mp4':
        return 'video/mp4';
      case '.webm':
        return 'video/webm';
      case '.mkv':
        return 'video/x-matroska';
      default:
        return 'application/octet-stream';
    }
  }
}
