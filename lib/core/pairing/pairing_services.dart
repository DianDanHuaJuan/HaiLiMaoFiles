import 'dart:convert';
import 'dart:math';

import '../common/key_value_store.dart';
import '../identity/peer.dart';
import 'pair_password_service.dart';
import 'pairing_payload.dart';
import 'qr_crypto.dart';

/// 配对落表最小接口（peer_repository 实现之；测试可注入内存版）。
abstract class PeerWriter {
  Future<void> upsert(Peer peer);
}

/// enroll 请求体（两条引导路径共用，加密后传输）。
class EnrollRequest {
  const EnrollRequest({
    required this.ticket,
    required this.fingerprint,
    required this.deviceName,
    required this.model,
    this.listenPort,
  });

  /// 被扫方签发的一次性票据（扫码路径）；密码路径为空串。
  final String ticket;

  /// 发起方（扫码/输密码方）证书指纹。
  final String fingerprint;

  final String deviceName;
  final String model;

  /// 发起方常驻宿主监听端口（被扫方写 lastSeenAddress 用）。
  final int? listenPort;

  Map<String, Object?> toJson() => {
        'ticket': ticket,
        'fp': fingerprint,
        'name': deviceName,
        'model': model,
        'listenPort': listenPort,
      };

  static EnrollRequest fromJson(Map<String, dynamic> json) => EnrollRequest(
        ticket: json['ticket'] as String? ?? '',
        fingerprint: json['fp'] as String,
        deviceName: json['name'] as String,
        model: json['model'] as String,
        listenPort: json['listenPort'] as int?,
      );
}

/// enroll 应答体（服务方回写自己的身份 + 共享 secret）。
class EnrollResponse {
  const EnrollResponse({
    required this.fingerprint,
    required this.deviceName,
    required this.model,
    required this.secret,
  });

  final String fingerprint;
  final String deviceName;
  final String model;

  /// 配对时签发的 Bearer 共享密钥（hex 64 字符），仅在加密应答通道内回传。
  final String secret;

  Map<String, Object?> toJson() => {
        'fp': fingerprint,
        'name': deviceName,
        'model': model,
        'secret': secret,
      };

  static EnrollResponse fromJson(Map<String, dynamic> json) => EnrollResponse(
        fingerprint: json['fp'] as String,
        deviceName: json['name'] as String,
        model: json['model'] as String,
        secret: json['secret'] as String? ?? '',
      );
}

/// 配对结果（client 侧落表用）。
class PairingResult {
  const PairingResult({
    required this.peer,
    required this.host,
    required this.port,
  });

  final Peer peer;
  final String host;
  final int port;
}

/// 扫码方构造的加密 enroll 包（含己方临时公钥，供宿主协商）。
class QrEnrollPackage {
  const QrEnrollPackage({
    required this.sealed,
    required this.clientPublicKey,
    required this.sessionKey,
  });

  final String sealed;
  final String clientPublicKey;
  final List<int> sessionKey;
}

/// 本机身份回调（避免 PairingHostService 依赖 DeviceIdentityService 具体类）。
typedef LocalIdentityProvider =
    Future<({String fingerprint, String name, String model})> Function();

/// 被配对侧（服务方）：生成二维码 + 处理 enroll + 写 peer 表。
///
/// 扫码与密码两条引导共用 enroll 落表路径（决策 #15：等效信任）。
class PairingHostService {
  PairingHostService({
    required this.peerRepository,
    required this.keyValueStore,
    required this.identity,
    required this.localAddress,
    required this.port,
    PairingTicketRegistry? ticketRegistry,
    PairPasswordService? passwordService,
    PairingCrypto? crypto,
  })  : _ticketRegistry = ticketRegistry ?? PairingTicketRegistry(),
        _passwordService =
            passwordService ?? PairPasswordService(keyValueStore: keyValueStore),
        _crypto = crypto ?? PairingCrypto();

  final PeerWriter peerRepository;
  final KeyValueStore keyValueStore;
  final LocalIdentityProvider identity;
  final String localAddress;
  final int port;

  final PairingTicketRegistry _ticketRegistry;
  final PairPasswordService _passwordService;
  final PairingCrypto _crypto;

  /// 生成二维码载荷（展示给对方扫；含 X25519 临时公钥）。
  Future<PairingPayload> buildQrPayload() async {
    final self = await identity();
    final keyPair = await _crypto.generateEphemeralKeyPair();
    final publicKey = await _crypto.publicKeyBytes(keyPair);
    final privateKey = await keyPair.extractPrivateKeyBytes();
    final ticket = _ticketRegistry.issue(privateKeyBytes: privateKey);
    return PairingPayload(
      version: PairingPayload.supportedVersion,
      host: localAddress,
      port: port,
      deviceName: self.name,
      model: self.model,
      fingerprint: self.fingerprint,
      ticket: ticket,
      serverPublicKey: base64Url.encode(publicKey),
    );
  }

  /// 当前配对密码（概览展示）。
  Future<String> pairingPassword() => _passwordService.password();

  /// 密码校验（pair_password_endpoint 用，含限速）。
  Future<bool> verifyPassword(String candidate) =>
      _passwordService.verify(candidate);

  /// 扫码 enroll（X25519；明文 ticket 用于取回宿主临时私钥）。
  ///
  /// [remoteIp]：TCP 连接远端 IP；与 enroll.listenPort 拼成 lastSeenAddress。
  Future<String?> handleQrEnroll({
    required String sealed,
    required String clientPublicKey,
    required String ticket,
    String? remoteIp,
  }) async {
    final privateKeyBytes = _ticketRegistry.peekPrivateKey(ticket);
    if (privateKeyBytes == null) return null;

    List<int> peerPublic;
    try {
      peerPublic = base64Url.decode(base64Url.normalize(clientPublicKey));
    } catch (_) {
      return null;
    }

    final hostKeyPair =
        await _crypto.keyPairFromPrivateBytes(privateKeyBytes);
    final key = await _crypto.deriveSharedKey(
      ephemeralPrivate: hostKeyPair,
      peerPublicKeyBytes: peerPublic,
    );
    final opened = await _crypto.open(key: key, sealed: sealed);
    if (opened == null) return null;
    final request = EnrollRequest.fromJson(opened);

    if (request.ticket != ticket || !_ticketRegistry.consume(ticket)) {
      return null;
    }

    final response = await _writePeer(request, remoteIp: remoteIp);
    return _crypto.seal(key: key, plaintext: response.toJson());
  }

  /// 处理加密 enroll（密码路径：密码派生密钥）。
  Future<String?> handlePasswordEnroll({
    required String sealed,
    String? remoteIp,
  }) async {
    final key =
        await _passwordService.deriveKey(await _passwordService.password());
    final opened = await _crypto.open(key: key, sealed: sealed);
    if (opened == null) return null;
    final request = EnrollRequest.fromJson(opened);

    final response = await _writePeer(request, remoteIp: remoteIp);
    return _crypto.seal(key: key, plaintext: response.toJson());
  }

  Future<EnrollResponse> _writePeer(
    EnrollRequest request, {
    String? remoteIp,
  }) async {
    final self = await identity();
    final secret = _generateSecret();
    final dialAddress = remoteIp == null
        ? null
        : '$remoteIp:${request.listenPort ?? port}';
    await peerRepository.upsert(Peer(
      fingerprint: request.fingerprint,
      name: request.deviceName,
      model: request.model,
      pairedAt: DateTime.now().millisecondsSinceEpoch,
      secret: secret,
      lastSeenAddress: dialAddress,
    ));
    return EnrollResponse(
      fingerprint: self.fingerprint,
      deviceName: self.name,
      model: self.model,
      secret: secret,
    );
  }

  String _generateSecret() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// 发起侧（客户端）：扫码/输密码 → 加密 enroll 上报 → 写 peer 表。
class PairingClientService {
  PairingClientService({required this.peerRepository, PairingCrypto? crypto})
      : _crypto = crypto ?? PairingCrypto();

  final PeerWriter peerRepository;
  final PairingCrypto _crypto;

  /// 密码配对：构造加密 enroll 载荷。
  Future<String> buildPasswordEnroll({
    required String password,
    required String fingerprint,
    required String deviceName,
    required String model,
    required int listenPort,
  }) async {
    final key = await _crypto.deriveKeyFromPassword(password);
    return _crypto.seal(
      key: key,
      plaintext: EnrollRequest(
        ticket: '',
        fingerprint: fingerprint,
        deviceName: deviceName,
        model: model,
        listenPort: listenPort,
      ).toJson(),
    );
  }

  /// 扫码配对：X25519 协商 + 加密 enroll。
  Future<QrEnrollPackage> buildQrEnroll({
    required PairingPayload payload,
    required String fingerprint,
    required String deviceName,
    required String model,
    required int listenPort,
  }) async {
    final clientKeyPair = await _crypto.generateEphemeralKeyPair();
    final clientPublic = await _crypto.publicKeyBytes(clientKeyPair);
    final serverPublic =
        base64Url.decode(base64Url.normalize(payload.serverPublicKey));
    final sessionKey = await _crypto.deriveSharedKey(
      ephemeralPrivate: clientKeyPair,
      peerPublicKeyBytes: serverPublic,
    );
    final sealed = await _crypto.seal(
      key: sessionKey,
      plaintext: EnrollRequest(
        ticket: payload.ticket,
        fingerprint: fingerprint,
        deviceName: deviceName,
        model: model,
        listenPort: listenPort,
      ).toJson(),
    );
    return QrEnrollPackage(
      sealed: sealed,
      clientPublicKey: base64Url.encode(clientPublic),
      sessionKey: sessionKey,
    );
  }

  /// 扫码配对：解密应答并落表（指纹一致性校验后入表）。
  Future<PairingResult?> consumeQrResponse({
    required PairingPayload payload,
    required String sealedResponse,
    required List<int> sessionKey,
  }) async {
    final opened = await _crypto.open(
      key: sessionKey,
      sealed: sealedResponse,
    );
    if (opened == null) return null;
    final response = EnrollResponse.fromJson(opened);
    if (response.fingerprint != payload.fingerprint) return null;

    final peer = Peer(
      fingerprint: response.fingerprint,
      name: response.deviceName,
      model: response.model,
      pairedAt: DateTime.now().millisecondsSinceEpoch,
      secret: response.secret,
      lastSeenAddress: '${payload.host}:${payload.port}',
    );
    await peerRepository.upsert(peer);
    return PairingResult(
      peer: peer,
      host: payload.host,
      port: payload.port,
    );
  }

  /// 密码配对：解密应答并落表。
  Future<PairingResult?> consumePasswordResponse({
    required String password,
    required String sealedResponse,
    required String host,
    required int port,
  }) async {
    final key = await _crypto.deriveKeyFromPassword(password);
    final opened = await _crypto.open(key: key, sealed: sealedResponse);
    if (opened == null) return null;
    final response = EnrollResponse.fromJson(opened);

    final peer = Peer(
      fingerprint: response.fingerprint,
      name: response.deviceName,
      model: response.model,
      pairedAt: DateTime.now().millisecondsSinceEpoch,
      secret: response.secret,
      lastSeenAddress: '$host:$port',
    );
    await peerRepository.upsert(peer);
    return PairingResult(peer: peer, host: host, port: port);
  }
}
