import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/di/service_locator.dart';
import '../../../app/router/route_paths.dart';
import '../../../core/discovery/peer_registry.dart';
import '../../../core/network/peer_api_client.dart';

/// 已配对设备落地页：NAS 开 → 文件预览；否则气泡聊天。
Future<String> peerLandingPath(String fingerprint) async {
  final online = _onlineOf(fingerprint);
  if (online?.nasService == true) {
    return RoutePaths.deviceFilesFor(fingerprint);
  }

  // announce 尚未带 nas 时，用 /api/v1/info caps 兜底
  try {
    final PeerApiResponse? response =
        await serviceLocator.peerApiClient().get(fingerprint, '/api/v1/info');
    if (response != null && response.statusCode == 200) {
      final data = response.data;
      if (data != null) {
        final Map<String, dynamic> map = data is Map
            ? Map<String, dynamic>.from(data)
            : jsonDecode(data.toString()) as Map<String, dynamic>;
        final caps = map['caps'];
        if (caps is List && caps.any((c) => c.toString() == 'nas')) {
          serviceLocator.peerRegistry().markNasService(fingerprint, true);
          return RoutePaths.deviceFilesFor(fingerprint);
        }
      }
    }
  } catch (_) {}

  return RoutePaths.deviceChatFor(fingerprint);
}

Future<void> openPairedPeer(BuildContext context, String fingerprint) async {
  final path = await peerLandingPath(fingerprint);
  if (!context.mounted) return;
  context.go(path);
}

OnlinePeer? _onlineOf(String fingerprint) {
  for (final o in serviceLocator.peerRegistry().onlinePaired) {
    if (o.fingerprint == fingerprint) return o;
  }
  return null;
}
