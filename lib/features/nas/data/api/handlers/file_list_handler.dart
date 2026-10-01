import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shelf/shelf.dart';

import '../../../../../core/auth/peer_fingerprint_middleware.dart';
import '../../../../../core/identity/peer.dart';
import '../../../../../core/storage/media_library_service.dart';
import '../../../../../core/storage/share_reader.dart';
import '../../share_path_resolver.dart';

/// GET /api/v1/files?rootId=&path=
///
/// [rootId]：`fs`（或空）= 当前共享根；`library` = MediaStore 原机图库（扁平）。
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
        if (relPath.isNotEmpty && SharePathResolver.isUnsafeName(relPath)) {
          return Response.forbidden('invalid path');
        }

        if (rootId.isEmpty || rootId == 'fs') {
          final current = await resolver.currentRoot();
          rootId = current.id;
          final entries = await shareReader.listDirectory(
            rootId: rootId,
            relativePath: relPath,
          );
          return _ok(
            rootId: rootId,
            path: relPath,
            items: [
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
          );
        }

        if (rootId == MediaLibraryService.rootId) {
          // 扁平库：忽略子 path（无可进目录）
          final assets = await mediaLibrary.listAll();
          return _ok(
            rootId: MediaLibraryService.rootId,
            path: '',
            items: [
              for (final a in assets)
                {
                  'name': a.displayName,
                  'relativePath': a.relativePath,
                  'isDirectory': false,
                  'sizeBytes': a.sizeBytes,
                  'modifiedAtMs': a.modifiedAtMs,
                  'rootId': MediaLibraryService.rootId,
                  'rootDisplayName': MediaLibraryService.rootDisplayName,
                },
            ],
          );
        }

        final entries = await shareReader.listDirectory(
          rootId: rootId,
          relativePath: relPath,
        );
        return _ok(
          rootId: rootId,
          path: relPath,
          items: [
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
        );
      };

  Response _ok({
    required String rootId,
    required String path,
    required List<Map<String, Object?>> items,
  }) {
    return Response.ok(
      jsonEncode({
        'rootId': rootId,
        'path': path,
        'count': items.length,
        'items': items,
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
        if (SharePathResolver.isUnsafeName(rel)) {
          return Response.forbidden('invalid path');
        }

        if (rootId == 'fs') {
          rootId = (await resolver.currentRoot()).id;
        }

        if (rootId == MediaLibraryService.rootId) {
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
                  'content-type':
                      asset.mimeType.isEmpty ? 'application/octet-stream' : asset.mimeType,
                  'content-length': '$length',
                  'content-disposition':
                      'attachment; filename="${asset.displayName}"',
                },
              );
            }
          }
          final tempDir = await getTemporaryDirectory();
          final temp = await mediaLibrary.materializeTemp(asset, tempDir);
          if (temp == null || !await temp.exists()) {
            return Response.notFound('file not found');
          }
          final length = await temp.length();
          return Response.ok(
            temp.openRead(),
            headers: {
              'content-type':
                  asset.mimeType.isEmpty ? 'application/octet-stream' : asset.mimeType,
              'content-length': '$length',
              'content-disposition':
                  'attachment; filename="${asset.displayName}"',
            },
          );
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
}
