/// peer 实体（doc/01 §五 peers 表）：指纹=主键，删行即吊销（决策 #2）。
class Peer {
  const Peer({
    required this.fingerprint,
    required this.name,
    required this.model,
    required this.pairedAt,
    required this.secret,
    this.lastSeenAddress,
  });

  /// 对端证书 SHA-256 指纹（Device ID，主键）。
  final String fingerprint;

  /// 配对时经加密 enroll 通道交换的 Bearer 共享密钥（hex，32 字节）。
  /// 空串 = 无 secret（未完成新协议配对），认证中间件拒绝。
  final String secret;

  /// 显示名（配对时带入，可改名）。
  final String name;

  /// 设备型号（配对时带入）。
  final String model;

  /// 配对时间（Unix 毫秒）。
  final int pairedAt;

  /// 最近一次已知地址（host:port，announce/enroll 更新）。
  final String? lastSeenAddress;

  Peer copyWith({String? name, String? lastSeenAddress}) => Peer(
        fingerprint: fingerprint,
        name: name ?? this.name,
        model: model,
        pairedAt: pairedAt,
        secret: secret,
        lastSeenAddress: lastSeenAddress ?? this.lastSeenAddress,
      );

  Map<String, Object?> toMap() => {
        'fingerprint': fingerprint,
        'name': name,
        'model': model,
        'paired_at': pairedAt,
        'last_seen_address': lastSeenAddress,
        'secret': secret,
      };

  static Peer fromMap(Map<String, Object?> map) => Peer(
        fingerprint: map['fingerprint']! as String,
        name: map['name']! as String,
        model: map['model']! as String,
        pairedAt: map['paired_at']! as int,
        secret: map['secret'] as String? ?? '',
        lastSeenAddress: map['last_seen_address'] as String?,
      );
}
