import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../../../../../core/auth/peer_fingerprint_middleware.dart';
import '../../../../../core/identity/peer.dart';
import '../../../../../core/protocol/nas_api_paths.dart';
import '../services/dashboard_payload_builder.dart';
import '../services/video_hls_session_service.dart';

/// GET /api/v1/dashboard
class DashboardHandler {
  static const path = NasApiPaths.dashboard;

  DashboardHandler({required this.builder});

  final DashboardPayloadBuilder builder;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) return Response.unauthorized('peer required');
        final payload = await builder.build();
        return Response.ok(
          jsonEncode(payload),
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
}

/// POST /api/v1/backup/preflight  {sizeBytes}
class BackupPreflightHandler {
  static const path = NasApiPaths.backupPreflight;

  BackupPreflightHandler({
    required this.freeBytesForCurrentRoot,
    required this.reserveBytes,
  });

  final Future<int?> Function() freeBytesForCurrentRoot;
  final int reserveBytes;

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
        final sizeBytes = (body['sizeBytes'] as num?)?.toInt() ?? 0;
        final free = await freeBytesForCurrentRoot();
        final ok = free != null && free > sizeBytes + reserveBytes;
        return Response.ok(
          jsonEncode({
            'ok': ok,
            'freeBytes': free,
            'reserveBytes': reserveBytes,
            'needBytes': sizeBytes,
          }),
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
}

/// GET /api/v1/preview/hls?rootId=&name=
class PreviewHlsHandler {
  static const path = NasApiPaths.previewHls;

  PreviewHlsHandler({required this.sessionService});

  final VideoHlsSessionService sessionService;

  Handler get handler => (Request request) async {
        final peer = request.context[peerKey] as Peer?;
        if (peer == null) return Response.unauthorized('peer required');
        final rootId = request.url.queryParameters['rootId'] ?? '';
        final name = request.url.queryParameters['name'] ?? '';
        if (rootId.isEmpty || name.isEmpty) {
          return Response.badRequest(body: 'rootId and name required');
        }
        final info = await sessionService.resolve(
          rootId: rootId,
          fileName: name,
        );
        return Response.ok(
          jsonEncode(info),
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
}
