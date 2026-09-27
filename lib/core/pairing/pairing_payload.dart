import 'dart:convert';

/// NASPAIR4 配对载荷（doc/02 core/pairing：pairing_payload）。
///
/// 二维码内容：`NASPAIR4:<base64url(json)>`。载荷含被扫方连接信息、
/// 一次性票据与 X25519 临时公钥；扫码方携带自身指纹回 enroll（双向写表）。
class PairingPayload {
  const PairingPayload({
    required this.version,
    required this.host,
    required this.port,
    required this.deviceName,
    required this.model,
    required this.fingerprint,
    required this.ticket,
    required this.serverPublicKey,
    this.stableIdHash,
  });

  static const supportedVersion = 4;

  /// 协议版本（向后不兼容时递增）。
  final int version;

  /// 被扫方地址（IP 或主机名）。
  final String host;

  /// 被扫方配对端点端口。
  final int port;

  /// 被扫方设备名（预填显示）。
  final String deviceName;

  /// 被扫方设备型号。
  final String model;

  /// 被扫方证书指纹（扫码方校验 enroll 回包一致才入表）。
  final String fingerprint;

  /// 一次性票据（enroll 时带回，防重放）。
  final String ticket;

  /// 被扫方 X25519 临时公钥（base64url），扫码方用来协商会话密钥。
  final String serverPublicKey;

  /// 被扫方稳定物理线索哈希（可选；旧二维码可缺省）。
  final String? stableIdHash;

  Map<String, Object?> toJson() => {
        'v': version,
        'host': host,
        'port': port,
        'name': deviceName,
        'model': model,
        'fp': fingerprint,
        'ticket': ticket,
        'pk': serverPublicKey,
        if (stableIdHash != null && stableIdHash!.isNotEmpty)
          'sid': stableIdHash,
      };

  /// 编码为二维码字符串。
  String encode() =>
      'NASPAIR4:${base64Url.encode(utf8.encode(jsonEncode(toJson())))}';

  /// 解析二维码字符串；版本不符/格式错误返回 null。
  static PairingPayload? decode(String raw) {
    if (!raw.startsWith('NASPAIR4:')) return null;
    try {
      final json = jsonDecode(utf8.decode(
        base64Url.decode(raw.substring('NASPAIR4:'.length)),
      )) as Map<String, dynamic>;
      final sid = json['sid'] as String?;
      final payload = PairingPayload(
        version: json['v'] as int,
        host: json['host'] as String,
        port: json['port'] as int,
        deviceName: json['name'] as String,
        model: json['model'] as String,
        fingerprint: json['fp'] as String,
        ticket: json['ticket'] as String,
        serverPublicKey: json['pk'] as String? ?? '',
        stableIdHash: (sid != null && sid.isNotEmpty) ? sid : null,
      );
      if (payload.version != supportedVersion) return null;
      if (payload.serverPublicKey.isEmpty) return null;
      return payload;
    } catch (_) {
      return null;
    }
  }
}
