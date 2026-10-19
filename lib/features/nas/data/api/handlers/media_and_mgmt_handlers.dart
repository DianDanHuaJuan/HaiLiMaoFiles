import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';

import '../../../../../core/auth/peer_fingerprint_middleware.dart';
import '../../../../../core/identity/peer.dart';
import '../../../../../core/protocol/nas_api_paths.dart';
import '../../../../../core/storage/external_volume_browser.dart';
import '../../../../../core/storage/media_library_service.dart';
import '../../../../../core/storage/share_reader.dart';
import '../../nas_share_scope.dart';
import '../../share_path_resolver.dart';
import '../services/thumbnail_service.dart';

/// GET /api/v1/thumbnail?rootId=&name=&max=256
class ThumbnailHandler {
  static const path = NasApiPaths.thumbnail;

  ThumbnailHandler({
    required this.resolver,
    required this.thumbnails,
    required this.mediaLibrary,
    this.shareScope,
  });

  final SharePathResolver resolver;
  final ThumbnailService thumbnails;
  final MediaLibraryService mediaLibrary;
  final NasShareScope? shareScope;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) return Response.unauthorized('peer required');
        var rootId = request.url.queryParameters['rootId'] ?? '';
        final name = request.url.queryParameters['name'] ?? '';
        final max =
            int.tryParse(request.url.queryParameters['max'] ?? '') ?? 256;
        if (rootId.isEmpty || name.isEmpty) {
          return Response.badRequest(body: 'rootId and name required');
        }
        if (rootId == MediaLibraryService.rootId) {
          final asset = await mediaLibrary.findByRelativePath(name);
          if (asset == null) return Response.notFound('file not found');
          if (!libraryAssetAllowed(shareScope, asset)) {
            return Response.notFound('file not found');
          }
          final bytes = await mediaLibrary.thumbnailFor(
            asset,
            maxPx: max.clamp(32, 512),
          );
          if (bytes == null) return Response.notFound('no thumbnail');
          return Response.ok(
            bytes,
            headers: {
              'content-type': 'image/jpeg',
              'content-length': '${bytes.length}',
              'cache-control': 'private, max-age=3600',
            },
          );
        }
        final file = await resolveScopedFile(
          scope: shareScope,
          resolver: resolver,
          rootId: rootId,
          name: name,
        );
        if (file == null || !await file.exists()) {
          return Response.notFound('file not found');
        }
        final bytes =
            await thumbnails.thumbnailFor(file, maxPx: max.clamp(32, 512));
        if (bytes == null) return Response.notFound('no thumbnail');
        return Response.ok(
          bytes,
          headers: {
            'content-type': 'image/jpeg',
            'content-length': '${bytes.length}',
            'cache-control': 'private, max-age=3600',
          },
        );
      };
}

/// POST /api/v1/thumbnails/batch
class BatchThumbnailHandler {
  static const path = NasApiPaths.thumbnailsBatch;

  BatchThumbnailHandler({
    required this.resolver,
    required this.thumbnails,
    required this.mediaLibrary,
    this.shareScope,
  });

  final SharePathResolver resolver;
  final ThumbnailService thumbnails;
  final MediaLibraryService mediaLibrary;
  final NasShareScope? shareScope;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) return Response.unauthorized('peer required');
        Map<String, dynamic> body;
        try {
          body = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
        } catch (_) {
          return Response.badRequest(body: 'invalid json');
        }
        final max = (body['max'] as num?)?.toInt() ?? 128;
        final items = body['items'] as List<dynamic>? ?? const [];
        final out = <Map<String, dynamic>>[];
        const limit = 4;
        for (var i = 0; i < items.length; i += limit) {
          final slice = items.skip(i).take(limit).toList();
          final chunk = await Future.wait(slice.map((rawItem) async {
            final m = Map<String, dynamic>.from(rawItem as Map);
            var rootId = m['rootId'] as String? ?? '';
            final name = m['name'] as String? ?? '';
            if (rootId.isEmpty || name.isEmpty) {
              return {'rootId': rootId, 'name': name, 'ok': false};
            }
            if (rootId == MediaLibraryService.rootId) {
              final asset = await mediaLibrary.findByRelativePath(name);
              if (asset == null || !libraryAssetAllowed(shareScope, asset)) {
                return {'rootId': rootId, 'name': name, 'ok': false};
              }
              final bytes = await mediaLibrary.thumbnailFor(
                asset,
                maxPx: max.clamp(32, 512),
              );
              if (bytes == null) {
                return {'rootId': rootId, 'name': name, 'ok': false};
              }
              return {
                'rootId': rootId,
                'name': name,
                'ok': true,
                'jpegBase64': base64Encode(bytes),
              };
            }
            final file = await resolveScopedFile(
              scope: shareScope,
              resolver: resolver,
              rootId: rootId,
              name: name,
            );
            if (file == null || !await file.exists()) {
              return {'rootId': rootId, 'name': name, 'ok': false};
            }
            final bytes = await thumbnails.thumbnailFor(
              file,
              maxPx: max.clamp(32, 512),
            );
            if (bytes == null) {
              return {'rootId': rootId, 'name': name, 'ok': false};
            }
            return {
              'rootId': rootId,
              'name': name,
              'ok': true,
              'jpegBase64': base64Encode(bytes),
            };
          }));
          out.addAll(chunk);
        }
        return Response.ok(
          jsonEncode({'items': out}),
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
}

/// POST /api/v1/files/batch-delete
class BatchDeleteHandler {
  static const path = NasApiPaths.filesBatchDelete;

  BatchDeleteHandler({
    required this.shareReader,
    required this.mediaLibrary,
    this.shareScope,
  });

  final ShareReader shareReader;
  final MediaLibraryService mediaLibrary;
  final NasShareScope? shareScope;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) return Response.unauthorized('peer required');
        Map<String, dynamic> body;
        try {
          body =
              jsonDecode(await request.readAsString()) as Map<String, dynamic>;
        } catch (_) {
          return Response.badRequest(body: 'invalid json');
        }
        final items = body['items'] as List<dynamic>? ?? const [];
        var deleted = 0;
        final errors = <String>[];
        for (final rawItem in items) {
          final m = Map<String, dynamic>.from(rawItem as Map);
          var rootId = m['rootId'] as String? ?? '';
          final rel = ((m['relativePath'] as String?) ??
                  (m['name'] as String?) ??
                  '')
              .replaceAll('\\', '/');
          if (rootId.isEmpty || rel.isEmpty) {
            errors.add('$rootId/$rel: bad args');
            continue;
          }
          try {
            final bool ok;
            if (rootId == MediaLibraryService.rootId) {
              final asset = await mediaLibrary.findByRelativePath(rel);
              if (asset == null || !libraryAssetAllowed(shareScope, asset)) {
                ok = false;
              } else {
                ok = await mediaLibrary.deleteByRelativePath(rel);
              }
            } else if (shareScope?.isCustom == true &&
                !rootId.startsWith(ExternalVolumeBrowser.rootIdPrefix)) {
              ok = await shareScope!.deleteRelative(rel);
            } else if (rootId.startsWith(ExternalVolumeBrowser.rootIdPrefix)) {
              final browser = ExternalVolumeBrowser();
              final vol = browser.volumePathFromRootId(rootId);
              if (vol == null) {
                ok = false;
              } else if (shareScope?.isCustom == true) {
                final file = await browser.resolveFile(
                  volumePath: vol,
                  relativePath: rel,
                );
                ok = file != null &&
                    shareScope!.allows(file.path) &&
                    await browser.deleteEntry(
                      volumePath: vol,
                      relativePath: rel,
                    );
              } else {
                ok = await browser.deleteEntry(
                  volumePath: vol,
                  relativePath: rel,
                );
              }
            } else {
              if (rootId == 'fs') {
                // shareReader 需要真实 root id；fs 别名在此不解析，交给调用方。
              }
              ok = await shareReader.deleteEntry(
                rootId: rootId,
                relativePath: rel,
              );
            }
            if (ok) {
              deleted++;
            } else {
              errors.add('$rootId/$rel: missing or denied');
            }
          } catch (e) {
            errors.add('$rootId/$rel: $e');
          }
        }
        return Response.ok(
          jsonEncode({'deleted': deleted, 'errors': errors}),
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
}

/// GET /api/v1/device/profile
class DeviceProfileHandler {
  static const path = NasApiPaths.deviceProfile;

  DeviceProfileHandler({
    required this.identityFingerprint,
    required this.deviceName,
    required this.model,
    required this.nasEnabled,
    required this.shareDisplayName,
  });

  final Future<String> Function() identityFingerprint;
  final Future<String> Function() deviceName;
  final Future<String> Function() model;
  final bool Function() nasEnabled;
  final Future<String> Function() shareDisplayName;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) return Response.unauthorized('peer required');
        return Response.ok(
          jsonEncode({
            'fingerprint': await identityFingerprint(),
            'name': await deviceName(),
            'model': await model(),
            'nas': nasEnabled(),
            'shareRoot': await shareDisplayName(),
          }),
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
}

/// PUT /api/v1/files/upload?name= —— 写入共享根四分类（按文件名归类）。
class FileUploadHandler {
  static const path = NasApiPaths.filesUpload;

  FileUploadHandler({
    required this.resolver,
    required this.writeBytes,
  });

  final SharePathResolver resolver;
  final Future<({String fileName, String rootId})> Function({
    required String preferredFileName,
    required List<int> bytes,
    required String peerFingerprint,
  }) writeBytes;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) return Response.unauthorized('peer required');
        final name = request.url.queryParameters['name'] ?? '';
        if (name.isEmpty || SharePathResolver.isUnsafeName(name) || name.contains('/')) {
          return Response.badRequest(body: 'name required');
        }
        final bytes = await request.read().fold<List<int>>(
          <int>[],
          (prev, chunk) => prev..addAll(chunk),
        );
        final rootId = request.url.queryParameters['rootId'] ?? '';
        if (rootId.startsWith(ExternalVolumeBrowser.rootIdPrefix)) {
          final browser = ExternalVolumeBrowser();
          final vol = browser.volumePathFromRootId(rootId);
          if (vol == null || vol.isEmpty) {
            return Response.badRequest(body: 'invalid external root');
          }
          try {
            final stored = await browser.writeFile(
              volumePath: vol,
              relativeDir: request.url.queryParameters['dir'] ?? '',
              fileName: p.basename(name),
              bytes: bytes,
            );
            if (stored == null) {
              return Response.notFound('external directory not found');
            }
            return Response.ok(
              jsonEncode({
                'ok': true,
                'name': stored,
                'rootId': rootId,
              }),
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          } catch (e) {
            return Response.internalServerError(
              body: '$e',
              headers: {'content-type': 'text/plain; charset=utf-8'},
            );
          }
        }
        try {
          final result = await writeBytes(
            preferredFileName: p.basename(name),
            bytes: bytes,
            peerFingerprint: peer.fingerprint,
          );
          return Response.ok(
            jsonEncode({
              'ok': true,
              'name': result.fileName,
              'rootId': result.rootId,
            }),
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        } catch (e) {
          return Response(
            507,
            body: '$e',
            headers: {'content-type': 'text/plain; charset=utf-8'},
          );
        }
      };
}

bool libraryAssetAllowed(NasShareScope? scope, MediaLibraryAsset asset) {
  if (scope?.isCustom != true) return true;
  final path = asset.absolutePath;
  if (path == null || path.isEmpty) return false;
  return scope!.allows(path);
}

Future<File?> resolveScopedFile({
  required NasShareScope? scope,
  required SharePathResolver resolver,
  required String rootId,
  required String name,
}) async {
  if (scope?.isCustom == true) {
    final file = scope!.resolveFile(name);
    if (file == null || !scope.allows(file.path)) return null;
    return file;
  }
  var id = rootId;
  if (id == 'fs') {
    id = (await resolver.currentRoot()).id;
  }
  return resolver.resolveFile(rootId: id, relativePath: name);
}
