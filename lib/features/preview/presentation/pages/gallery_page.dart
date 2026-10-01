import 'dart:async';
import 'dart:io';

import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/file_provider/file_entry.dart';
import '../../../../core/file_provider/file_thumbnail_loader.dart';
import '../../../../core/storage/media_library_service.dart';
import '../../../nas/data/api/handlers/file_list_handler.dart';

/// 全屏媒体画廊（对齐原 DiuBangNASClient GalleryPage 视觉与交互）。
class GalleryPage extends StatefulWidget {
  const GalleryPage({
    super.key,
    required this.mediaFiles,
    required this.initialIndex,
    required this.isSelf,
    this.peerFingerprint,
    this.thumbnails = const {},
  });

  final List<FileEntry> mediaFiles;
  final int initialIndex;
  final bool isSelf;
  final String? peerFingerprint;
  final Map<String, Uint8List> thumbnails;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  late final ExtendedPageController _pageController;
  late int _currentIndex;
  bool _isVideoFullscreen = false;
  bool _updatingFs = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.mediaFiles.length - 1);
    _pageController = ExtendedPageController(initialPage: _currentIndex);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    MediaKit.ensureInitialized();
  }

  @override
  void dispose() {
    clearGestureDetailsCache();
    _pageController.dispose();
    unawaited(
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]),
    );
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _close() {
    if (_isVideoFullscreen) {
      unawaited(_setVideoFullscreen(false));
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _setVideoFullscreen(bool value) async {
    if (_updatingFs || _isVideoFullscreen == value) return;
    _updatingFs = true;
    setState(() => _isVideoFullscreen = value);
    try {
      if (value) {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } else {
        await SystemChrome.setPreferredOrientations(const []);
      }
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } finally {
      _updatingFs = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mediaFiles.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text('无可预览媒体', style: TextStyle(color: Colors.white70)),
        ),
      );
    }

    return PopScope(
      canPop: !_isVideoFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isVideoFullscreen) {
          unawaited(_setVideoFullscreen(false));
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            ExtendedImageSlidePage(
              child: ExtendedImageGesturePageView.builder(
                controller: _pageController,
                itemCount: widget.mediaFiles.length,
                onPageChanged: (i) => setState(() => _currentIndex = i),
                itemBuilder: (context, index) {
                  final file = widget.mediaFiles[index];
                  final thumb = widget.thumbnails[file.relativePath] ??
                      widget.thumbnails['${file.rootId}|${file.relativePath}'];
                  return _GalleryMediaPage(
                    key: ValueKey('g-$index-${file.relativePath}'),
                    entry: file,
                    isActive: index == _currentIndex,
                    isSelf: widget.isSelf,
                    peerFingerprint: widget.peerFingerprint,
                    thumbnail: thumb,
                    isVideoFullscreen:
                        index == _currentIndex && _isVideoFullscreen,
                    onFullscreenChanged: _setVideoFullscreen,
                  );
                },
              ),
            ),
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              right: 12,
              child: IconButton(
                onPressed: _close,
                icon: const Icon(Icons.close, color: Colors.white, size: 28),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GalleryMediaPage extends StatefulWidget {
  const _GalleryMediaPage({
    super.key,
    required this.entry,
    required this.isActive,
    required this.isSelf,
    required this.peerFingerprint,
    required this.thumbnail,
    required this.isVideoFullscreen,
    required this.onFullscreenChanged,
  });

  final FileEntry entry;
  final bool isActive;
  final bool isSelf;
  final String? peerFingerprint;
  final Uint8List? thumbnail;
  final bool isVideoFullscreen;
  final Future<void> Function(bool) onFullscreenChanged;

  @override
  State<_GalleryMediaPage> createState() => _GalleryMediaPageState();
}

class _GalleryMediaPageState extends State<_GalleryMediaPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  Uint8List? _imageBytes;
  String? _localPath;
  bool _loading = true;
  String? _error;
  Player? _player;
  VideoController? _videoController;
  File? _tempVideo;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant _GalleryMediaPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive && widget.entry.isVideo) {
      if (widget.isActive) {
        unawaited(_ensureVideo());
      } else {
        unawaited(_disposeVideo());
      }
    }
  }

  @override
  void dispose() {
    unawaited(_disposeVideo());
    final t = _tempVideo;
    if (t != null) {
      t.delete().ignore();
    }
    super.dispose();
  }

  Future<void> _resolve() async {
    try {
      if (widget.entry.isImage) {
        await _resolveImage();
      } else if (widget.entry.isVideo) {
        if (widget.isActive) {
          await _ensureVideo();
        } else {
          setState(() => _loading = false);
        }
      } else {
        setState(() {
          _loading = false;
          _error = '不支持的类型';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _resolveImage() async {
    if (widget.isSelf) {
      if (widget.entry.rootId == MediaLibraryService.rootId) {
        final lib = serviceLocator.mediaLibraryService();
        final asset =
            await lib.findByRelativePath(widget.entry.relativePath);
        if (asset != null) {
          final path = asset.absolutePath;
          if (path != null && path.isNotEmpty && await File(path).exists()) {
            if (!mounted) return;
            setState(() {
              _localPath = path;
              _loading = false;
            });
            return;
          }
          final bytes = await lib.readBytes(asset);
          if (!mounted) return;
          setState(() {
            _imageBytes = bytes;
            _loading = false;
            if (bytes == null) _error = '图片加载失败';
          });
          return;
        }
      }
      final path = widget.entry.absolutePath;
      if (path != null && path.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _localPath = path;
          _loading = false;
        });
        return;
      }
    } else {
      final fp = widget.peerFingerprint;
      if (fp != null) {
        final bytes = await serviceLocator.peerApiClient().downloadBytes(
              fp,
              FileContentHandler.path,
              query: {
                'rootId': widget.entry.rootId,
                'path': widget.entry.relativePath,
              },
            );
        if (!mounted) return;
        setState(() {
          _imageBytes = bytes == null ? null : Uint8List.fromList(bytes);
          _loading = false;
          if (bytes == null) _error = '图片加载失败';
        });
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = '图片不可用';
    });
  }

  Future<void> _ensureVideo() async {
    if (_player != null) {
      if (widget.isActive) await _player!.play();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    String? path = widget.isSelf ? widget.entry.absolutePath : null;
    if (widget.isSelf &&
        widget.entry.rootId == MediaLibraryService.rootId) {
      final lib = serviceLocator.mediaLibraryService();
      final asset = await lib.findByRelativePath(widget.entry.relativePath);
      if (asset != null) {
        final abs = asset.absolutePath;
        if (abs != null && abs.isNotEmpty && await File(abs).exists()) {
          path = abs;
        } else {
          final tempDir = await getTemporaryDirectory();
          final temp = await lib.materializeTemp(asset, tempDir);
          path = temp?.path;
          _tempVideo = temp;
        }
      }
    } else if (!widget.isSelf && widget.peerFingerprint != null) {
      final dir = await getTemporaryDirectory();
      final dest = File(
        p.join(
          dir.path,
          'pv_${DateTime.now().millisecondsSinceEpoch}_${widget.entry.name}',
        ),
      );
      final n = await serviceLocator.peerApiClient().downloadToFile(
            widget.peerFingerprint!,
            FileContentHandler.path,
            destFile: dest,
            query: {
              'rootId': widget.entry.rootId,
              'path': widget.entry.relativePath,
            },
          );
      if (n != null) {
        path = dest.path;
        _tempVideo = dest;
      }
    }
    if (path == null || path.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '视频不可用';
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
      _videoController = controller;
      _localPath = path;
      _loading = false;
    });
  }

  Future<void> _disposeVideo() async {
    final p = _player;
    _player = null;
    _videoController = null;
    await p?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (widget.thumbnail != null)
            Image.memory(widget.thumbnail!, fit: BoxFit.contain),
          const Center(
            child: CircularProgressIndicator(color: Colors.white),
          ),
        ],
      );
    }
    if (_error != null) {
      return Center(
        child: Text(_error!, style: const TextStyle(color: Colors.white70)),
      );
    }

    if (widget.entry.isImage) {
      if (_localPath != null) {
        return ExtendedImage.file(
          File(_localPath!),
          fit: BoxFit.contain,
          mode: ExtendedImageMode.gesture,
          initGestureConfigHandler: (state) => GestureConfig(
            minScale: 1.0,
            maxScale: 4.0,
            animationMaxScale: 4.5,
            inPageView: true,
            initialScale: 1.0,
            cacheGesture: true,
          ),
        );
      }
      if (_imageBytes != null) {
        return ExtendedImage.memory(
          _imageBytes!,
          fit: BoxFit.contain,
          mode: ExtendedImageMode.gesture,
          initGestureConfigHandler: (state) => GestureConfig(
            minScale: 1.0,
            maxScale: 4.0,
            animationMaxScale: 4.5,
            inPageView: true,
            initialScale: 1.0,
            cacheGesture: true,
          ),
        );
      }
      return const Center(
        child: Text('图片不可用', style: TextStyle(color: Colors.white70)),
      );
    }

    if (widget.entry.isVideo) {
      if (!widget.isActive || _videoController == null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            if (widget.thumbnail != null)
              Image.memory(widget.thumbnail!, fit: BoxFit.contain)
            else
              const ColoredBox(color: Colors.black),
            const Center(
              child: Icon(Icons.play_circle_outline,
                  color: Colors.white54, size: 72),
            ),
          ],
        );
      }
      return Video(
        controller: _videoController!,
        controls: MaterialVideoControls,
      );
    }

    return const SizedBox.expand();
  }
}

extension on Future<FileSystemEntity> {
  void ignore() {
    then((_) {}, onError: (_) {});
  }
}

/// 从 files 页打开画廊（淡入，对齐原客户端）。
Future<void> openGalleryPreview({
  required BuildContext context,
  required List<FileEntry> mediaFiles,
  required FileEntry current,
  required bool isSelf,
  String? peerFingerprint,
}) async {
  if (mediaFiles.isEmpty) return;
  final index = mediaFiles.indexWhere(
    (e) =>
        e.rootId == current.rootId && e.relativePath == current.relativePath,
  );
  if (index < 0) return;

  final thumbs = <String, Uint8List>{};
  for (final e in mediaFiles) {
    final bytes = await FileThumbnailLoader.instance.load(
      entry: e,
      isSelf: isSelf,
      peerFingerprint: peerFingerprint,
      maxPx: 128,
    );
    if (bytes != null) {
      thumbs['${e.rootId}|${e.relativePath}'] = bytes;
      thumbs[e.relativePath] = bytes;
    }
  }
  if (!context.mounted) return;

  await Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, animation, secondaryAnimation) => GalleryPage(
        mediaFiles: mediaFiles,
        initialIndex: index,
        isSelf: isSelf,
        peerFingerprint: peerFingerprint,
        thumbnails: thumbs,
      ),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    ),
  );
}
