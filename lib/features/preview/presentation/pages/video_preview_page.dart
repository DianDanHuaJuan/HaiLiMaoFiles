import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../app/di/service_locator.dart';
import '../../../nas/data/api/handlers/file_list_handler.dart';
import '../preview_args.dart';

/// 视频预览（本机文件 / 远程下载到临时目录后播放）。
class VideoPreviewPage extends StatefulWidget {
  const VideoPreviewPage({super.key, required this.args});

  final PreviewArgs args;

  @override
  State<VideoPreviewPage> createState() => _VideoPreviewPageState();
}

class _VideoPreviewPageState extends State<VideoPreviewPage> {
  Player? _player;
  VideoController? _controller;
  String? _error;
  bool _loading = true;
  File? _tempFile;

  @override
  void initState() {
    super.initState();
    MediaKit.ensureInitialized();
    _open();
  }

  Future<void> _open() async {
    try {
      String? path = widget.args.localPath;
      if (path == null || path.isEmpty) {
        path = await _downloadRemote();
      }
      if (path == null || path.isEmpty) {
        setState(() {
          _loading = false;
          _error = '无法获取视频文件';
        });
        return;
      }
      final player = Player();
      final controller = VideoController(player);
      await player.open(Media(Uri.file(path).toString()));
      if (!mounted) {
        await player.dispose();
        return;
      }
      setState(() {
        _player = player;
        _controller = controller;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<String?> _downloadRemote() async {
    final args = widget.args;
    if (!args.canFetchRemote) return null;
    final dir = await getTemporaryDirectory();
    final name = p.basename(args.relativePath!);
    final dest = File(p.join(dir.path, 'preview_${DateTime.now().millisecondsSinceEpoch}_$name'));
    final n = await serviceLocator.peerApiClient().downloadToFile(
          args.peerFingerprint!,
          FileContentHandler.path,
          destFile: dest,
          query: {
            'rootId': args.rootId,
            'path': args.relativePath,
          },
        );
    if (n == null) return null;
    _tempFile = dest;
    return dest.path;
  }

  @override
  void dispose() {
    _player?.dispose();
    final temp = _tempFile;
    if (temp != null) {
      temp.delete().ignore();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          widget.args.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : _error != null
              ? Center(
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.white70),
                    textAlign: TextAlign.center,
                  ),
                )
              : Center(
                  child: Video(
                    controller: _controller!,
                    controls: MaterialVideoControls,
                  ),
                ),
    );
  }
}

extension on Future<FileSystemEntity> {
  void ignore() {
    // fire-and-forget delete
    then((_) {}, onError: (_) {});
  }
}
