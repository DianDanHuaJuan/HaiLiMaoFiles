import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../../../../core/auth/peer_fingerprint_middleware.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';

/// 连接测试端点（GET /api/v1/ping）——第一个走 HMAC 验签的日常端点。
///
/// 信任链路闭环证明：客户端（peer_api_client 签名 + 证书固定）→
/// 服务端（认证中间件三层验证）→ 应答本机身份。阶段 2 互传端点
/// 复用同一守卫模式。
class PingEndpoint {
  static const path = '/api/v1/ping';

  PingEndpoint({required this.identityService});

  final DeviceIdentityService identityService;

  Handler get handler => (Request request) async {
        // 认证中间件已验签并注入 peer（exemptPaths 不含本路径）
        final peer = request.context[peerKey] as Peer?;
        final identity = await identityService.identity;
        return Response.ok(
          jsonEncode({
            'pong': true,
            'server': {
              'fingerprint': identity.fingerprint,
              'name': identity.deviceName,
              'model': identity.model,
            },
            'peer': peer == null
                ? null
                : {
                    'fingerprint': peer.fingerprint,
                    'name': peer.name,
                  },
          }),
          headers: {'content-type': 'application/json'},
        );
      };
}
