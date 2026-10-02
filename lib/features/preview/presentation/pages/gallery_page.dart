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
import '../../../../core/storage/public_media_saver.dart';
import '../../../nas/data/api/handlers/file_list_handler.dart';
import '../cubit/gallery_original_download_state.dart';

/// 全屏媒体画廊（对齐原 DiuBangNASClient：预览 / 查看原图 / 下载原图 / 视频在线播）。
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
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.black,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.black,
    ));
    MediaKit.ensureInitialized();
    // 画廊内限制 Flutter ImageCache，避免与预览字节叠加爆内存。
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSize = 40;
    cache.maximumSizeBytes = 80 << 20;
    WidgetsBinding.instance.addPostFrameCallback((_) => _prefetchAround(_currentIndex));
  }

  @override
  void dispose() {
    clearGestureDetailsCache();
    _pageController.dispose();
    PaintingBinding.instance.imageCache.clear();
    unawaited(
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]),
    );
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _prefetchAround(int index) {
    unawaited(
      PreviewImageLoader.instance.prefetchNeighbors(
        mediaFiles: widget.mediaFiles,
        centerIndex: index,
        isSelf: widget.isSelf,
        peerFingerprint: widget.peerFingerprint,
        radius: 2,
      ),
    );
  }

  void _close() {
    if (_isVideoFullscreen) {
      unawaited(_setVideoFullscreen(false));
      return;
    }
    Navigator.of(context, rootNavigator: true).maybePop();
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
        body: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExtendedImageSlidePage(
                // 默认会用 Theme.scaffoldBackgroundColor（本项目米色），强制纯黑。
                slidePageBackgroundHandler: (offset, pageSize) =>
                    defaultSlidePageBackgroundHandler(
                      offset: offset,
                      pageSize: pageSize,
                      color: Colors.black,
                      pageGestureAxis: SlideAxis.both,
                    ),
                child: ExtendedImageGesturePageView.builder(
                  controller: _pageController,
                  itemCount: widget.mediaFiles.length,
                  onPageChanged: (i) {
                    setState(() => _currentIndex = i);
                    _prefetchAround(i);
                  },
                  itemBuilder: (context, index) {
                    final file = widget.mediaFiles[index];
                    final thumb = widget.thumbnails[file.relativePath] ??
                        widget.thumbnails['${file.rootId}|${file.relativePath}'];
                    return ColoredBox(
                      color: Colors.black,
                      child: _GalleryMediaPage(
                        key: ValueKey('${file.rootId}|${file.relativePath}'),
                        entry: file,
                        isActive: index == _currentIndex,
                        isSelf: widget.isSelf,
                        peerFingerprint: widget.peerFingerprint,
                        thumbnail: thumb,
                        isVideoFullscreen:
                            _isVideoFullscreen && index == _currentIndex,
                        onFullscreenChanged: _setVideoFullscreen,
                      ),
                    );
                  },
                ),
              ),
              if (!_isVideoFullscreen)
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 8,
                  right: 8,
                  child: IconButton(
                    onPressed: _close,
                    icon: const Icon(Icons.close, color: Colors.white, size: 28),
                  ),
                ),
            ],
          ),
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

class _GalleryMediaPageState extends State<_GalleryMediaPage> {
  Uint8List? _previewBytes;
  String? _previewPath;
  bool _loading = true;
  String? _error;
  Player? _player;
  VideoController? _videoController;
  GalleryOriginalDownloadState _original =
      GalleryOriginalDownloadState.idle;
  final _saver = PublicMediaSaver();

  @override
  void initState() {
    super.initState();
    // 仅激活页解析；邻页靠 Gallery ±2 磁盘预取，禁止 KeepAlive 全量常驻。
    if (widget.isActive || widget.entry.isImage) {
      unawaited(_resolve());
    } else {
      _loading = false;
    }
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
    super.dispose();
  }

  Future<void> _resolve() async {
    try {
      if (widget.entry.isImage) {
        await _resolveImagePreview();
      } else if (widget.entry.isVideo) {
        if (widget.isActive) {
          await _ensureVideo();
        } else {
          if (mounted) setState(() => _loading = false);
        }
      } else {
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '不支持的类型';
          });
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  /// 预览层：磁盘缓存 → 大缩略图；本机有路径时可直开文件。不对端直接拉整图。
  Future<void> _resolveImagePreview() async {
    if (widget.isSelf) {
      final path = widget.entry.absolutePath;
      if (path != null && path.isNotEmpty && await File(path).exists()) {
        if (!mounted) return;
        setState(() {
          _previewPath = path;
          _original = GalleryOriginalDownloadState(localPath: path);
          _loading = false;
        });
        return;
      }
      if (widget.entry.rootId == MediaLibraryService.rootId ||
          (widget.entry.contentUri != null &&
              widget.entry.contentUri!.isNotEmpty)) {
        // 优先预览缩略图（1280），避免 readBytes 整图撑爆内存。
        final preview = await PreviewImageLoader.instance.loadPreview(
          entry: widget.entry,
          isSelf: true,
          peerFingerprint: null,
        );
        if (!mounted) return;
        if (preview != null && preview.isNotEmpty) {
          setState(() {
            _previewBytes = preview;
            _loading = false;
          });
          return;
        }
        final lib = serviceLocator.mediaLibraryService();
        final asset =
            await lib.findByRelativePath(widget.entry.relativePath);
        if (asset != null) {
          if (asset.absolutePath != null &&
              asset.absolutePath!.isNotEmpty &&
              await File(asset.absolutePath!).exists()) {
            if (!mounted) return;
            setState(() {
              _previewPath = asset.absolutePath;
              _original =
                  GalleryOriginalDownloadState(localPath: asset.absolutePath);
              _loading = false;
            });
            return;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '图片不可用';
      });
      return;
    }

    final fp = widget.peerFingerprint;
    if (fp == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '图片不可用';
      });
      return;
    }

    final preview = await PreviewImageLoader.instance.loadPreview(
      entry: widget.entry,
      isSelf: false,
      peerFingerprint: fp,
    );
    if (!mounted) return;
    if (preview != null && preview.isNotEmpty) {
      setState(() {
        _previewBytes = preview;
        _loading = false;
      });
      return;
    }
    // 预览失败再退回 content（小图场景）。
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
      _previewBytes = bytes == null ? null : Uint8List.fromList(bytes);
      _loading = false;
      if (bytes == null) _error = '图片加载失败';
    });
  }

  Future<File> _originalCacheFile() async {
    final dir = await getTemporaryDirectory();
    final cacheDir = Directory(p.join(dir.path, 'wenjian_original_previews'));
    await cacheDir.create(recursive: true);
    final safe = '${widget.entry.rootId}_${widget.entry.relativePath}'
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File(p.join(cacheDir.path, safe));
  }

  Future<void> _viewOriginal() async {
    if (_original.isDownloading || _original.isSaving) return;
    if (_original.isOriginalReady) {
      await _saveOriginal();
      return;
    }
    if (widget.isSelf) {
      final path = _previewPath ?? widget.entry.absolutePath;
      if (path != null && path.isNotEmpty && await File(path).exists()) {
        if (!mounted) return;
        setState(() {
          _original = GalleryOriginalDownloadState(localPath: path);
          _previewPath = path;
          _previewBytes = null;
        });
        return;
      }
      // MediaStore / 无绝对路径：物化到缓存再视为原图。
      if (widget.entry.rootId == MediaLibraryService.rootId ||
          (widget.entry.contentUri != null &&
              widget.entry.contentUri!.isNotEmpty)) {
        if (!mounted) return;
        setState(() {
          _original = const GalleryOriginalDownloadState(
            isDownloading: true,
            progress: 0,
          );
        });
        try {
          final lib = serviceLocator.mediaLibraryService();
          final asset =
              await lib.findByRelativePath(widget.entry.relativePath);
          if (asset == null) {
            if (!mounted) return;
            setState(() {
              _original = const GalleryOriginalDownloadState(
                errorMessage: '原图不可用',
              );
            });
            return;
          }
          if (asset.absolutePath != null &&
              asset.absolutePath!.isNotEmpty &&
              await File(asset.absolutePath!).exists()) {
            if (!mounted) return;
            setState(() {
              _original =
                  GalleryOriginalDownloadState(localPath: asset.absolutePath);
              _previewPath = asset.absolutePath;
              _previewBytes = null;
            });
            return;
          }
          final dest = await _originalCacheFile();
          final bytes = await lib.readBytes(asset);
          if (!mounted) return;
          if (bytes == null || bytes.isEmpty) {
            setState(() {
              _original = const GalleryOriginalDownloadState(
                errorMessage: '原图读取失败',
              );
            });
            return;
          }
          await dest.writeAsBytes(bytes, flush: true);
          if (!mounted) return;
          setState(() {
            _original = GalleryOriginalDownloadState(localPath: dest.path);
            _previewPath = dest.path;
            _previewBytes = null;
          });
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _original = GalleryOriginalDownloadState(errorMessage: '$e');
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _original = const GalleryOriginalDownloadState(errorMessage: '原图不可用');
      });
      return;
    }
    final fp = widget.peerFingerprint;
    if (fp == null) return;

    setState(() {
      _original = const GalleryOriginalDownloadState(
        isDownloading: true,
        progress: 0,
      );
    });
    try {
      final dest = await _originalCacheFile();
      if (await dest.exists() && await dest.length() > 0) {
        if (!mounted) return;
        setState(() {
          _original = GalleryOriginalDownloadState(localPath: dest.path);
          _previewPath = dest.path;
          _previewBytes = null;
        });
        return;
      }
      final n = await serviceLocator.peerApiClient().downloadToFile(
            fp,
            FileContentHandler.path,
            destFile: dest,
            query: {
              'rootId': widget.entry.rootId,
              'path': widget.entry.relativePath,
            },
            onBytes: (c) {
              final total = widget.entry.sizeBytes;
              if (!mounted || total <= 0) return;
              setState(() {
                _original = _original.copyWith(
                  isDownloading: true,
                  progress: (c / total).clamp(0.0, 1.0),
                );
              });
            },
          );
      if (!mounted) return;
      if (n == null || n <= 0) {
        setState(() {
          _original = const GalleryOriginalDownloadState(
            errorMessage: '原图下载失败',
          );
        });
        return;
      }
      setState(() {
        _original = GalleryOriginalDownloadState(localPath: dest.path);
        _previewPath = dest.path;
        _previewBytes = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _original = GalleryOriginalDownloadState(errorMessage: '$e');
      });
    }
  }

  Future<void> _saveOriginal() async {
    final path = _original.localPath;
    if (path == null || path.isEmpty || _original.isSaving) return;
    setState(() {
      _original = _original.copyWith(isSaving: true, errorMessage: null);
    });
    final uri = await _saver.saveFile(
      absolutePath: path,
      displayName: widget.entry.name,
    );
    if (!mounted) return;
    if (uri == null) {
      setState(() {
        _original = _original.copyWith(
          isSaving: false,
          errorMessage: '保存到相册失败',
        );
      });
      return;
    }
    setState(() {
      _original = _original.copyWith(
        isSaving: false,
        publicUri: uri,
        errorMessage: null,
      );
    });
  }

  Future<void> _ensureVideo() async {
    if (_player != null) {
      if (widget.isActive) await _player!.play();
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      MediaKit.ensureInitialized();
      final player = Player(
        configuration: const PlayerConfiguration(bufferSize: 32 * 1024 * 1024),
      );
      final controller = VideoController(player);

      if (widget.isSelf) {
        String? path = widget.entry.absolutePath;
        if ((path == null || path.isEmpty) &&
            widget.entry.rootId == MediaLibraryService.rootId) {
          final asset = await serviceLocator
              .mediaLibraryService()
              .findByRelativePath(widget.entry.relativePath);
          if (asset != null) {
            final dir = await getTemporaryDirectory();
            final file = await serviceLocator
                .mediaLibraryService()
                .materializeTemp(asset, dir);
            path = file?.path;
          }
        }
        if (path == null || path.isEmpty) {
          throw Exception('本地视频不可用');
        }
        await player.open(Media(path), play: widget.isActive);
      } else {
        final fp = widget.peerFingerprint;
        if (fp == null) throw Exception('缺少对端');
        final target =
            await serviceLocator.peerApiClient().authenticatedGetTarget(
                  fp,
                  FileContentHandler.path,
                  query: {
                    'rootId': widget.entry.rootId,
                    'path': widget.entry.relativePath,
                  },
                );
        if (target == null) throw Exception('无法解析播放地址');
        final platform = player.platform;
        if (platform is NativePlayer) {
          // 局域网自签证书：鉴权靠 Bearer；TLS 钉扎由配对表保证信任边界。
          await platform.setProperty('tls-verify', 'no');
          await platform.setProperty('demuxer-max-bytes', '256MiB');
          await platform.setProperty('stream-buffer-size', '8MB');
        }
        await player.open(
          Media(target.url, httpHeaders: target.headers),
          play: widget.isActive,
        );
      }

      if (!mounted) {
        await player.dispose();
        return;
      }
      setState(() {
        _player = player;
        _videoController = controller;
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

  Future<void> _disposeVideo() async {
    final player = _player;
    _player = null;
    _videoController = null;
    if (player != null) {
      try {
        await player.dispose();
      } catch (_) {}
    }
  }


  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Text(_error!, style: const TextStyle(color: Colors.white70)),
      );
    }

    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    if (widget.entry.isVideo) {
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_videoController != null)
              MaterialVideoControlsTheme(
                normal: _videoControlsTheme(),
                fullscreen: _videoControlsTheme(),
                child: Video(
                  controller: _videoController!,
                  controls: MaterialVideoControls,
                  fill: Colors.black,
                ),
              )
            else
              _buildPlaceholder(showSpinner: _loading),
            Positioned(
              bottom: 48 + bottomSafe,
              right: 16,
              child: _VideoDownloadButton(
                state: _original,
                onTap: () {
                  if (_original.isOriginalReady) {
                    unawaited(_saveOriginal());
                  } else {
                    unawaited(_viewOriginal());
                  }
                },
              ),
            ),
          ],
        ),
      );
    }

    final originalFile = _original.localPath != null
        ? File(_original.localPath!)
        : null;
    final showOriginal = _original.isOriginalReady &&
        originalFile != null &&
        originalFile.existsSync() &&
        originalFile.lengthSync() > 0;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showOriginal)
            ExtendedImage.file(
              originalFile,
              fit: BoxFit.contain,
              mode: ExtendedImageMode.gesture,
              initGestureConfigHandler: (_) => GestureConfig(
                minScale: 1,
                maxScale: 4,
                animationMinScale: 0.8,
                animationMaxScale: 4.5,
                inPageView: true,
              ),
            )
          else if (_previewPath != null)
            ExtendedImage.file(
              File(_previewPath!),
              fit: BoxFit.contain,
              mode: ExtendedImageMode.gesture,
              initGestureConfigHandler: (_) => GestureConfig(
                minScale: 1,
                maxScale: 4,
                animationMinScale: 0.8,
                animationMaxScale: 4.5,
                inPageView: true,
              ),
            )
          else if (_previewBytes != null)
            ExtendedImage.memory(
              _previewBytes!,
              fit: BoxFit.contain,
              mode: ExtendedImageMode.gesture,
              initGestureConfigHandler: (_) => GestureConfig(
                minScale: 1,
                maxScale: 4,
                animationMinScale: 0.8,
                animationMaxScale: 4.5,
                inPageView: true,
              ),
            )
          else
            _buildPlaceholder(showSpinner: _loading),
          Positioned(
            bottom: 32 + bottomSafe,
            left: 0,
            right: 0,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: _OriginalActionButton(
                fileSize: widget.entry.sizeBytes,
                state: _original,
                onTapViewOriginal: () => unawaited(_viewOriginal()),
                onTapSaveOriginal: () => unawaited(_saveOriginal()),
              ),
            ),
          ),
        ],
      ),
    );
  }

  MaterialVideoControlsThemeData _videoControlsTheme() {
    return MaterialVideoControlsThemeData(
      seekOnDoubleTap: true,
      seekOnDoubleTapForwardDuration: const Duration(seconds: 5),
      seekOnDoubleTapBackwardDuration: const Duration(seconds: 5),
      speedUpOnLongPress: true,
      speedUpFactor: 2.0,
      controlsHoverDuration: const Duration(seconds: 5),
      bottomButtonBar: [
        const MaterialPlayOrPauseButton(),
        const MaterialPositionIndicator(),
        const Spacer(),
        IconButton(
          onPressed: () =>
              widget.onFullscreenChanged(!widget.isVideoFullscreen),
          color: Colors.white,
          icon: Icon(
            widget.isVideoFullscreen
                ? Icons.fullscreen_exit
                : Icons.fullscreen,
          ),
        ),
      ],
      seekBarMargin: const EdgeInsets.only(left: 16, right: 16, bottom: 48),
      bottomButtonBarMargin: const EdgeInsets.only(
        left: 16,
        right: 8,
        bottom: 4,
      ),
      buttonBarHeight: 40,
    );
  }

  Widget _buildPlaceholder({required bool showSpinner}) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (widget.thumbnail != null)
            Image.memory(widget.thumbnail!, fit: BoxFit.contain),
          if (showSpinner)
            const Center(
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 3,
              ),
            )
          else if (widget.thumbnail == null)
            const Center(
              child: Icon(Icons.play_circle_outline,
                  color: Colors.white54, size: 64),
            ),
        ],
      ),
    );
  }
}

class _OriginalActionButton extends StatelessWidget {
  const _OriginalActionButton({
    required this.fileSize,
    required this.state,
    required this.onTapViewOriginal,
    required this.onTapSaveOriginal,
  });

  final int fileSize;
  final GalleryOriginalDownloadState state;
  final VoidCallback onTapViewOriginal;
  final VoidCallback onTapSaveOriginal;

  String _formatSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    if (state.isSaved) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(24),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle, color: Colors.green, size: 18),
            SizedBox(width: 8),
            Text('已下载', style: TextStyle(color: Colors.green, fontSize: 14)),
          ],
        ),
      );
    }

    if (state.isOriginalReady) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: state.isSaving ? null : onTapSaveOriginal,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state.isSaving)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                else
                  const Icon(Icons.download_rounded, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Text(
                  state.isSaving ? '保存中...' : '下载原图',
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final size = _formatSize(fileSize);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: state.isDownloading || state.isSaving ? null : onTapViewOriginal,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Stack(
            children: [
              if (state.isDownloading)
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: state.progress.clamp(0.0, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state.isDownloading)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  else
                    Icon(
                      state.hasFailure
                          ? Icons.refresh_rounded
                          : Icons.visibility_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  const SizedBox(width: 8),
                  Text(
                    state.isDownloading
                        ? '下载中 ${(state.progress * 100).toStringAsFixed(0)}%'
                        : state.hasFailure
                            ? '重新查看原图'
                            : (size.isEmpty ? '查看原图' : '查看原图 ($size)'),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VideoDownloadButton extends StatelessWidget {
  const _VideoDownloadButton({
    required this.state,
    required this.onTap,
  });

  final GalleryOriginalDownloadState state;
  final VoidCallback onTap;

  bool get _canTap =>
      !state.isDownloading && !state.isSaving && !state.isSaved;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _canTap ? onTap : null,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (state.isDownloading)
                SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(
                    value: state.progress > 0 ? state.progress : null,
                    strokeWidth: 2.5,
                    color: Colors.white,
                  ),
                ),
              Icon(
                state.isSaved
                    ? Icons.check_rounded
                    : state.hasFailure
                        ? Icons.refresh_rounded
                        : Icons.download_rounded,
                color: state.isSaved ? Colors.greenAccent : Colors.white,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> openGalleryPreview({
  required BuildContext context,
  required List<FileEntry> mediaFiles,
  required FileEntry current,
  required bool isSelf,
  String? peerFingerprint,
  Map<String, Uint8List> thumbnails = const {},
}) async {
  if (mediaFiles.isEmpty) return;
  var initialIndex = mediaFiles.indexWhere(
    (e) =>
        e.rootId == current.rootId && e.relativePath == current.relativePath,
  );
  if (initialIndex < 0) initialIndex = 0;

  if (!context.mounted) return;
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  if (!context.mounted) return;
  try {
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        opaque: true,
        barrierColor: Colors.black,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (context, animation, secondaryAnimation) => GalleryPage(
          mediaFiles: mediaFiles,
          initialIndex: initialIndex,
          isSelf: isSelf,
          peerFingerprint: peerFingerprint,
          thumbnails: thumbnails,
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
            child: child,
          );
        },
      ),
    );
  } finally {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
}
