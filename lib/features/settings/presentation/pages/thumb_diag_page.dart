import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/debug/thumb_diag_log.dart';
import '../../../../core/storage/media_library_service.dart';

/// 无 USB 时的缩略图排障页：本机跑探针 → 屏幕显示 → 导出到共享目录供 NAS 拉取。
class ThumbDiagPage extends StatefulWidget {
  const ThumbDiagPage({super.key});

  @override
  State<ThumbDiagPage> createState() => _ThumbDiagPageState();
}

class _ThumbDiagPageState extends State<ThumbDiagPage> {
  static const _msChannel = MethodChannel('com.diubangwenjian/mediastore');
  static const _thumbChannel = MethodChannel('com.diubangwenjian/thumbnail');

  var _running = false;
  String? _reportPath;
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = ThumbDiagLog.updates.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _reportPath = null;
    });
    ThumbDiagLog.enabled = true;
    ThumbDiagLog.clear();
    ThumbDiagLog.log('PROBE_START', {
      'platform': Platform.operatingSystem,
      'version': Platform.operatingSystemVersion,
    });

    try {
      await _probePermission();
      await _probeNativeMediaStore();
      await _probeLibrary();
      await _probeFileChannel();
      await _probeNativeDiag();
      await _probeShareRootImages();
    } catch (e, st) {
      ThumbDiagLog.log('PROBE_CRASH', {'error': '$e', 'stack': '$st'});
    }

    final path = await ThumbDiagLog.flushReport(
      roots: serviceLocator.storageRootStore(),
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _reportPath = path;
    });
  }

  Future<void> _probePermission() async {
    final before = await Permission.storage.status;
    ThumbDiagLog.log('PERM_STORAGE_BEFORE', {
      'status': before.toString(),
      'isGranted': before.isGranted,
      'isDenied': before.isDenied,
      'isPermanentlyDenied': before.isPermanentlyDenied,
      'isRestricted': before.isRestricted,
    });
    if (!before.isGranted) {
      final after = await Permission.storage.request();
      ThumbDiagLog.log('PERM_STORAGE_AFTER_REQUEST', {
        'status': after.toString(),
        'isGranted': after.isGranted,
        'isPermanentlyDenied': after.isPermanentlyDenied,
      });
      if (!after.isGranted) {
        ThumbDiagLog.log('PERM_HINT', {
          'msg':
              'Android 7 无存储权限时 MediaStore 常返回空。请到系统设置开启存储权限后重跑。',
        });
      }
    }
  }

  Future<void> _probeNativeMediaStore() async {
    try {
      final raw = await _msChannel.invokeMapMethod<String, dynamic>(
        'diagMediaStoreQuery',
      );
      final details = <String, Object?>{};
      if (raw != null) {
        for (final e in raw.entries) {
          details[e.key] = e.value is Map ? '${e.value}' : e.value;
        }
      }
      ThumbDiagLog.log('MEDIASTORE_DIAG', details);
    } catch (e) {
      ThumbDiagLog.log('MEDIASTORE_DIAG_FAIL', {'error': '$e'});
    }
  }

  Future<void> _probeNativeDiag() async {
    final lib = serviceLocator.mediaLibraryService();
    final assets = await lib.listAll(forceRefresh: true);
    final images = assets.where((a) => a.isImage).take(3).toList();
    if (images.isEmpty) {
      ThumbDiagLog.log('NATIVE_DIAG_SKIP', {'reason': 'no_library_images'});
      return;
    }
    for (final asset in images) {
      try {
        final raw = await _msChannel.invokeMapMethod<String, dynamic>(
          'diagThumbnailFromUri',
          {
            'uri': asset.contentUri,
            'path': asset.absolutePath,
            'maxPx': 192,
          },
        );
        final details = <String, Object?>{'name': asset.displayName};
        if (raw != null) {
          for (final e in raw.entries) {
            details[e.key] = e.value;
          }
        }
        ThumbDiagLog.log('NATIVE_DIAG', details);
      } catch (e) {
        ThumbDiagLog.log('NATIVE_DIAG_FAIL', {
          'name': asset.displayName,
          'uri': asset.contentUri,
          'error': '$e',
        });
      }
    }
  }

  Future<void> _probeLibrary() async {
    final lib = serviceLocator.mediaLibraryService();
    lib.invalidateCache();
    ThumbDiagLog.log('LIBRARY_LIST_BEGIN');
    List<MediaLibraryAsset> assets;
    try {
      assets = await lib.listAll(forceRefresh: true);
      ThumbDiagLog.log('LIBRARY_LIST_OK', {
        'count': assets.length,
        'images': assets.where((a) => a.isImage).length,
        'videos': assets.where((a) => a.isVideo).length,
        'audio': assets.where((a) => a.isAudio).length,
      });
    } catch (e) {
      ThumbDiagLog.log('LIBRARY_LIST_FAIL', {'error': '$e'});
      return;
    }

    final images = assets.where((a) => a.isImage).take(5).toList();
    ThumbDiagLog.log('LIBRARY_SAMPLE', {
      'take': images.length,
      'names': [for (final a in images) a.displayName],
    });

    for (final asset in images) {
      final sw = Stopwatch()..start();
      try {
        final bytes = await lib.thumbnailFor(asset, maxPx: 192);
        ThumbDiagLog.log('LIBRARY_THUMB', {
          'name': asset.displayName,
          'uri': asset.contentUri,
          'path': asset.absolutePath,
          'bytes': bytes?.length ?? 0,
          'ok': bytes != null && bytes.isNotEmpty,
          'ms': sw.elapsedMilliseconds,
        });
      } catch (e) {
        ThumbDiagLog.log('LIBRARY_THUMB_FAIL', {
          'name': asset.displayName,
          'uri': asset.contentUri,
          'error': '$e',
          'ms': sw.elapsedMilliseconds,
        });
      }
    }
  }

  Future<void> _probeFileChannel() async {
    final lib = serviceLocator.mediaLibraryService();
    final assets = await lib.listAll();
    final withPath = assets
        .where(
          (a) =>
              a.isImage &&
              a.absolutePath != null &&
              a.absolutePath!.trim().isNotEmpty,
        )
        .take(3)
        .toList();

    if (withPath.isEmpty) {
      ThumbDiagLog.log('FILE_PROBE_SKIP', {'reason': 'no_library_paths'});
      return;
    }

    for (final asset in withPath) {
      await _probeOneFile(asset.displayName, asset.absolutePath!);
      await _probeOneUri(asset.displayName, asset.contentUri);
    }
  }

  /// 图库为空时，扫共享根下图片，仍可验证 ThumbnailBridge / Dart 回退。
  Future<void> _probeShareRootImages() async {
    try {
      final root = await serviceLocator.storageRootStore().ensureCurrent();
      final dir = Directory(root.uriOrPath);
      ThumbDiagLog.log('SHARE_ROOT_SCAN', {'path': dir.path});
      if (!await dir.exists()) {
        ThumbDiagLog.log('SHARE_ROOT_MISSING');
        return;
      }
      final images = <File>[];
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path).toLowerCase();
        if (ext == '.jpg' ||
            ext == '.jpeg' ||
            ext == '.png' ||
            ext == '.webp') {
          images.add(entity);
          if (images.length >= 3) break;
        }
      }
      ThumbDiagLog.log('SHARE_ROOT_IMAGES', {
        'found': images.length,
        'names': [for (final f in images) p.basename(f.path)],
      });
      for (final file in images) {
        await _probeOneFile(p.basename(file.path), file.path);
      }
    } catch (e) {
      ThumbDiagLog.log('SHARE_ROOT_FAIL', {'error': '$e'});
    }
  }

  Future<void> _probeOneFile(String name, String path) async {
    final exists = await File(path).exists();
    ThumbDiagLog.log('FILE_PROBE', {
      'name': name,
      'path': path,
      'exists': exists,
    });
    if (!exists) return;

    final sw1 = Stopwatch()..start();
    try {
      final raw = await _thumbChannel.invokeMethod<dynamic>('loadThumbnail', {
        'path': path,
        'maxPx': 192,
      });
      final len = raw is List ? raw.length : (raw == null ? 0 : -1);
      ThumbDiagLog.log('FILE_NATIVE', {
        'name': name,
        'type': raw.runtimeType.toString(),
        'bytes': len,
        'ok': len > 0,
        'ms': sw1.elapsedMilliseconds,
      });
    } on PlatformException catch (e) {
      ThumbDiagLog.log('FILE_NATIVE_PLATFORM_ERR', {
        'name': name,
        'code': e.code,
        'message': e.message,
        'details': '${e.details}',
        'ms': sw1.elapsedMilliseconds,
      });
    } catch (e) {
      ThumbDiagLog.log('FILE_NATIVE_FAIL', {
        'name': name,
        'error': '$e',
        'ms': sw1.elapsedMilliseconds,
      });
    }

    final sw2 = Stopwatch()..start();
    try {
      final bytes = await serviceLocator
          .thumbnailService()
          .thumbnailFor(File(path), maxPx: 192);
      ThumbDiagLog.log('FILE_SERVICE', {
        'name': name,
        'bytes': bytes?.length ?? 0,
        'ok': bytes != null && bytes.isNotEmpty,
        'ms': sw2.elapsedMilliseconds,
      });
    } catch (e) {
      ThumbDiagLog.log('FILE_SERVICE_FAIL', {
        'name': name,
        'error': '$e',
        'ms': sw2.elapsedMilliseconds,
      });
    }
  }

  Future<void> _probeOneUri(String name, String uri) async {
    final sw = Stopwatch()..start();
    try {
      final raw = await _msChannel.invokeMethod<dynamic>(
        'loadThumbnailFromUri',
        {'uri': uri, 'maxPx': 192},
      );
      final len = raw is List ? raw.length : (raw == null ? 0 : -1);
      ThumbDiagLog.log('URI_NATIVE', {
        'name': name,
        'uri': uri,
        'type': raw.runtimeType.toString(),
        'bytes': len,
        'ok': len > 0,
        'ms': sw.elapsedMilliseconds,
      });
    } on PlatformException catch (e) {
      ThumbDiagLog.log('URI_NATIVE_PLATFORM_ERR', {
        'name': name,
        'uri': uri,
        'code': e.code,
        'message': e.message,
        'details': '${e.details}',
        'ms': sw.elapsedMilliseconds,
      });
    } catch (e) {
      ThumbDiagLog.log('URI_NATIVE_FAIL', {
        'name': name,
        'uri': uri,
        'error': '$e',
        'ms': sw.elapsedMilliseconds,
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = ThumbDiagLog.snapshot();
    return Scaffold(
      appBar: AppBar(
        title: const Text('缩略图诊断'),
        actions: [
          TextButton(
            onPressed: _running ? null : () => unawaited(_run()),
            child: Text(_running ? '进行中…' : '开始探测'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(
              '会先申请存储权限再查 MediaStore。若仍为空，请到系统设置打开存储权限后重跑。\n'
              '报告在共享目录「其他」。\n'
              '${_reportPath == null ? '' : '报告：${p.basename(_reportPath!)}'}',
              style: const TextStyle(fontSize: 13, height: 1.35),
            ),
          ),
          if (_reportPath != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SelectableText(
                _reportPath!,
                style: const TextStyle(fontSize: 12, color: Color(0xFF666666)),
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: lines.length,
              itemBuilder: (context, i) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: SelectableText(
                    lines[i],
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      height: 1.3,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
