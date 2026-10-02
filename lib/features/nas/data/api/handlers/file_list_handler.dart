import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';

import '../../../../../core/auth/peer_fingerprint_middleware.dart';
import '../../../../../core/identity/peer.dart';
import '../../../../../core/storage/media_library_service.dart';
import '../../../../../core/storage/share_reader.dart';
import '../../share_path_resolver.dart';

/// GET /api/v1/files?rootId=&path=
///
/// - `rootId` 空或 `library`：MediaStore 媒体（path 可选 image|video|audio）
/// - `rootId=fs`：当前共享根目录树
class FileListHandler {
  static const path = '/api/v1/files';

  FileListHandler({
    required this.shareReader,
    required this.resolver,
    required this.mediaLibrary,
  });

  final ShareReader shareReader;
  final SharePathResolver resolver;
  final MediaLibraryService mediaLibrary;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) {
          return Response.unauthorized('peer required');
        }

        var rootId = request.url.queryParameters['rootId'] ?? '';
        final relPath = (request.url.queryParameters['path'] ?? '')
            .replaceAll('\\', '/');
        if (relPath.isNotEmpty &&
            rootId != MediaLibraryService.rootId &&
            rootId.isNotEmpty &&
            rootId != 'library' &&
            SharePathResolver.isUnsafeName(relPath)) {
          return Response.forbidden('invalid path');
        }

        // 默认对外媒体墙；文件树请显式 rootId=fs。
        if (rootId.isEmpty || rootId == MediaLibraryService.rootId) {
          return _libraryResponse(relPath);
        }

        if (rootId == 'fs') {
          final current = await resolver.currentRoot();
          rootId = current.id;
        }

        final entries = await shareReader.listDirectory(
          rootId: rootId,
          relativePath: relPath,
        );
        return Response.ok(
          jsonEncode({
            'rootId': rootId,
            'path': relPath,
            'count': entries.length,
            'items': [
              for (final e in entries)
                {
                  'name': e.fileName,
                  'relativePath': e.relativePath,
                  'isDirectory': e.isDirectory,
                  'sizeBytes': e.sizeBytes,
                  'modifiedAtMs': e.modifiedAtMs,
                  'rootId': e.rootId,
                  'rootDisplayName': e.rootDisplayName,
                },
            ],
          }),
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };

  Future<Response> _libraryResponse(String pathFilter) async {
    final assets = await mediaLibrary.listFiltered(path: pathFilter);
    return Response.ok(
      jsonEncode({
        'rootId': MediaLibraryService.rootId,
        'path': pathFilter,
        'count': assets.length,
        'items': [
          for (final a in assets)
            {
              'name': a.displayName.isEmpty ? a.id : a.displayName,
              'relativePath': a.relativePath,
              'isDirectory': false,
              'sizeBytes': a.sizeBytes,
              'modifiedAtMs': a.modifiedAtMs,
              'rootId': MediaLibraryService.rootId,
              'rootDisplayName': MediaLibraryService.rootDisplayName,
              'contentUri': a.contentUri,
            },
        ],
      }),
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

/// GET /api/v1/files/content?rootId=&path=  （兼容 name=）
class FileContentHandler {
  static const path = '/api/v1/files/content';

  FileContentHandler({
    required this.resolver,
    required this.mediaLibrary,
  });

  final SharePathResolver resolver;
  final MediaLibraryService mediaLibrary;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) {
          return Response.unauthorized('peer required');
        }
        var rootId = request.url.queryParameters['rootId'] ?? '';
        final rel = (request.url.queryParameters['path'] ??
                request.url.queryParameters['name'] ??
                '')
            .replaceAll('\\', '/');
        if (rootId.isEmpty || rel.isEmpty) {
          return Response.badRequest(body: 'rootId and path required');
        }
        if (rootId == MediaLibraryService.rootId) {
          return _libraryContent(rel);
        }
        if (SharePathResolver.isUnsafeName(rel)) {
          return Response.forbidden('invalid path');
        }
        if (rootId == 'fs') {
          rootId = (await resolver.currentRoot()).id;
        }

        final file =
            await resolver.resolveFile(rootId: rootId, relativePath: rel);
        if (file == null || !await file.exists()) {
          return Response.notFound('file not found');
        }

        final length = await file.length();
        final name = p.basename(file.path);
        return Response.ok(
          file.openRead(),
          headers: {
            'content-type': 'application/octet-stream',
            'content-length': '$length',
            'content-disposition': 'attachment; filename="$name"',
          },
        );
      };

  Future<Response> _libraryContent(String rel) async {
    final asset = await mediaLibrary.findByRelativePath(rel);
    if (asset == null) return Response.notFound('file not found');
    final path = asset.absolutePath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) {
        final length = await file.length();
        return Response.ok(
          file.openRead(),
          headers: {
            'content-type': asset.mimeType.isEmpty
                ? 'application/octet-stream'
                : asset.mimeType,
            'content-length': '$length',
            'content-disposition':
                'attachment; filename="${asset.displayName}"',
          },
        );
      }
    }
    final bytes = await mediaLibrary.readBytes(asset);
    if (bytes == null) return Response.notFound('file not found');
    return Response.ok(
      bytes,
      headers: {
        'content-type':
            asset.mimeType.isEmpty ? 'application/octet-stream' : asset.mimeType,
        'content-length': '${bytes.length}',
        'content-disposition': 'attachment; filename="${asset.displayName}"',
      },
    );
  }
}
