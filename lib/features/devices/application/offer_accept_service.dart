import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../../../core/common/app_exception.dart';
import '../../../core/common/app_logger.dart';
import '../../../core/network/peer_api_client.dart';
import '../../../core/realtime/realtime_connection_registry.dart';
import '../../../core/realtime/realtime_event.dart';
import '../../../core/realtime/realtime_session_service.dart';
import '../../../core/storage/share_writer.dart';
import '../../../core/task/sha256_stream_calculator.dart';
import '../../../core/task/transfer_task.dart';
import '../../../core/task/transfer_task_store.dart';
import '../data/repositories/chat_repository.dart';
import '../domain/entities/chat_message.dart';

/// 默认报价 TTL（24h）。
const offerTtl = Duration(hours: 24);

/// 互传编排：发文件报价 / 同步 pending / 确认下载 / 回执。
class OfferAcceptService {
  OfferAcceptService({
    required TransferTaskStore taskStore,
    required ChatRepository chatRepository,
    required PeerApiClient peerApiClient,
    required ShareWriter shareWriter,
    required RealtimeSessionService session,
    required RealtimeConnectionRegistry hubRegistry,
    Sha256StreamCalculator sha256 = const Sha256StreamCalculator(),
  })  : _tasks = taskStore,
        _chat = chatRepository,
        _api = peerApiClient,
        _writer = shareWriter,
        _session = session,
        _hub = hubRegistry,
        _sha256 = sha256;

  final TransferTaskStore _tasks;
  final ChatRepository _chat;
  final PeerApiClient _api;
  final ShareWriter _writer;
  final RealtimeSessionService _session;
  final RealtimeConnectionRegistry _hub;
  final Sha256StreamCalculator _sha256;

  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  String _newId(String prefix) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final r = Random().nextInt(0xFFFFFF).toRadixString(16);
    return '${prefix}_${now}_$r';
  }

  /// 选文件 → 创建本机 offer 任务 + 出站聊天行 → 尽量推送给对端。
  Future<List<TransferTask>> sendFiles({
    required String peerFingerprint,
    required List<File> files,
  }) async {
    final created = <TransferTask>[];
    for (final file in files) {
      if (!await file.exists()) continue;
      final size = await file.length();
      final hash = await _sha256.hashFile(file);
      final id = _newId('offer');
      final now = DateTime.now().millisecondsSinceEpoch;
      final task = TransferTask(
        id: id,
        type: TransferTaskType.p2pOffer,
        state: TransferTaskState.offered,
        peerFingerprint: peerFingerprint,
        fileName: p.basename(file.path),
        sizeBytes: size,
        createdAtMs: now,
        updatedAtMs: now,
        sha256Hex: hash,
        localPath: file.path,
        ttlExpireAtMs: now + offerTtl.inMilliseconds,
      );
      await _tasks.upsert(task);
      await _chat.save(
        ChatMessage(
          id: _newId('msg'),
          peerFingerprint: peerFingerprint,
          direction: ChatDirection.outbound,
          kind: ChatMessageKind.offer,
          body: id,
          createdAtMs: now,
        ),
      );
      created.add(task);

      final event = RealtimeEvent.create(
        type: RealtimeEventType.offer,
        id: id,
        payload: {
          'taskId': id,
          'fileName': task.fileName,
          'sizeBytes': task.sizeBytes,
          'sha256': task.sha256Hex,
          'ttlExpireAtMs': task.ttlExpireAtMs,
        },
      );
      // 优先：本机 hub 上已有对端连入；其次主动拨号推送。
      final pushed = _hub.sendTo(peerFingerprint, event);
      if (!pushed) {
        final ok = await _session.connect(peerFingerprint);
        if (ok) await _session.send(event);
      }
    }
    _notify();
    return created;
  }

  /// 发送文字。
  Future<ChatMessage> sendText({
    required String peerFingerprint,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const AppException(code: 'empty', message: '消息为空');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final msg = ChatMessage(
      id: _newId('msg'),
      peerFingerprint: peerFingerprint,
      direction: ChatDirection.outbound,
      kind: ChatMessageKind.text,
      body: trimmed,
      createdAtMs: now,
    );
    await _chat.save(msg);

    final event = RealtimeEvent.create(
      type: RealtimeEventType.chat,
      payload: {'messageId': msg.id, 'text': trimmed},
    );
    final pushed = _hub.sendTo(peerFingerprint, event);
    if (!pushed) {
      final ok = await _session.connect(peerFingerprint);
      if (ok) await _session.send(event);
    }
    // HTTP 兜底：对端未在线 WS 时仍落对方库
    await _api.post(
      peerFingerprint,
      '/api/v1/chat',
      body: {
        'id': msg.id,
        'text': trimmed,
        'createdAtMs': now,
      },
    );
    _notify();
    return msg;
  }

  /// 从对端拉取 pending offers，写入本机 inbound 任务与聊天行。
  Future<int> syncPendingFromPeer(String peerFingerprint) async {
    final response = await _api.get(
      peerFingerprint,
      '/api/v1/transfer/pending',
    );
    if (response == null || response.data is! Map) return 0;
    final items = (response.data as Map)['items'] as List? ?? const [];
    var added = 0;
    for (final raw in items) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final id = map['id'] as String?;
      if (id == null || id.isEmpty) continue;
      final existing = await _tasks.findById(id);
      if (existing != null) continue;
      final now = DateTime.now().millisecondsSinceEpoch;
      final task = TransferTask(
        id: id,
        type: TransferTaskType.p2pDownload,
        state: TransferTaskState.offered,
        peerFingerprint: peerFingerprint,
        fileName: map['fileName'] as String? ?? 'file',
        sizeBytes: map['sizeBytes'] as int? ?? 0,
        createdAtMs: map['createdAtMs'] as int? ?? now,
        updatedAtMs: now,
        sha256Hex: map['sha256'] as String?,
        ttlExpireAtMs: map['ttlExpireAtMs'] as int?,
      );
      await _tasks.upsert(task);
      await _chat.save(
        ChatMessage(
          id: _newId('msg'),
          peerFingerprint: peerFingerprint,
          direction: ChatDirection.inbound,
          kind: ChatMessageKind.offer,
          body: id,
          createdAtMs: task.createdAtMs,
        ),
      );
      added++;
    }
    if (added > 0) _notify();
    return added;
  }

  /// 处理入站 realtime 事件（hub / session）。
  Future<void> handleInboundEvent(
    String peerFingerprint,
    RealtimeEvent event,
  ) async {
    switch (event.type) {
      case RealtimeEventType.chat:
        final text = event.payload['text'] as String? ?? '';
        final id = event.payload['messageId'] as String? ?? event.id;
        if (text.isEmpty) return;
        final existing = await _chat.findById(id);
        if (existing != null) return;
        await _chat.save(
          ChatMessage(
            id: id,
            peerFingerprint: peerFingerprint,
            direction: ChatDirection.inbound,
            kind: ChatMessageKind.text,
            body: text,
            createdAtMs: event.timestampMs,
          ),
        );
        _notify();
        return;
      case RealtimeEventType.offer:
        await _ingestRemoteOffer(peerFingerprint, event.payload);
        return;
      case RealtimeEventType.accept:
        final taskId = event.payload['taskId'] as String?;
        if (taskId == null) return;
        await _tasks.updateState(taskId, TransferTaskState.accepted);
        _notify();
        return;
      case RealtimeEventType.receipt:
        final taskId = event.payload['taskId'] as String?;
        if (taskId == null) return;
        final ok = event.payload['ok'] as bool? ?? false;
        await _tasks.updateState(
          taskId,
          ok ? TransferTaskState.done : TransferTaskState.failed,
          errorMessage: event.payload['error'] as String?,
        );
        _notify();
        return;
      case RealtimeEventType.ping:
      case RealtimeEventType.pong:
      case RealtimeEventType.unknown:
        return;
    }
  }

  Future<void> _ingestRemoteOffer(
    String peerFingerprint,
    Map<String, dynamic> payload,
  ) async {
    final id = payload['taskId'] as String?;
    if (id == null) return;
    if (await _tasks.findById(id) != null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final task = TransferTask(
      id: id,
      type: TransferTaskType.p2pDownload,
      state: TransferTaskState.offered,
      peerFingerprint: peerFingerprint,
      fileName: payload['fileName'] as String? ?? 'file',
      sizeBytes: payload['sizeBytes'] as int? ?? 0,
      createdAtMs: now,
      updatedAtMs: now,
      sha256Hex: payload['sha256'] as String?,
      ttlExpireAtMs: payload['ttlExpireAtMs'] as int?,
    );
    await _tasks.upsert(task);
    await _chat.save(
      ChatMessage(
        id: _newId('msg'),
        peerFingerprint: peerFingerprint,
        direction: ChatDirection.inbound,
        kind: ChatMessageKind.offer,
        body: id,
        createdAtMs: now,
      ),
    );
    _notify();
  }

  /// 接收方确认：下载原件 → 落盘 → 回执。
  Future<void> acceptOffer(String taskId) async {
    final task = await _tasks.findById(taskId);
    if (task == null) {
      throw const AppException(code: 'not_found', message: '报价不存在');
    }
    if (task.state != TransferTaskState.offered &&
        task.state != TransferTaskState.accepted) {
      throw const AppException(code: 'bad_state', message: '报价状态不可确认');
    }
    final ttl = task.ttlExpireAtMs;
    if (ttl != null && DateTime.now().millisecondsSinceEpoch > ttl) {
      await _tasks.updateState(taskId, TransferTaskState.expired);
      _notify();
      throw const AppException(code: 'expired', message: '报价已过期');
    }

    await _tasks.updateState(taskId, TransferTaskState.transferring);
    _notify();

    try {
      final bytes = await _api.downloadBytes(
        task.peerFingerprint,
        '/api/v1/transfer/payload',
        query: {'id': taskId},
      );
      if (bytes == null) {
        throw const AppException(code: 'download', message: '下载失败');
      }
      if (task.sha256Hex != null && task.sha256Hex!.isNotEmpty) {
        final hash = await _sha256.hashBytes(bytes);
        if (hash != task.sha256Hex) {
          throw const AppException(code: 'checksum', message: '校验失败');
        }
      }
      final written = await _writer.writeBytes(
        preferredFileName: task.fileName,
        bytes: bytes,
      );
      await _tasks.updateState(
        taskId,
        TransferTaskState.done,
        bytesTransferred: bytes.length,
        localPath: written.absolutePath,
      );

      final receipt = RealtimeEvent.create(
        type: RealtimeEventType.receipt,
        payload: {
          'taskId': taskId,
          'ok': true,
          'sha256': task.sha256Hex,
        },
      );
      _hub.sendTo(task.peerFingerprint, receipt);
      await _session.connect(task.peerFingerprint);
      await _session.send(receipt);
      await _api.post(
        task.peerFingerprint,
        '/api/v1/transfer/receipt',
        body: {'taskId': taskId, 'ok': true, 'sha256': task.sha256Hex},
      );
      _notify();
    } catch (e, st) {
      AppLogger.log(
        'accept failed: $e',
        scope: 'transfer',
        error: e,
        stackTrace: st,
      );
      await _tasks.updateState(
        taskId,
        TransferTaskState.failed,
        errorMessage: e.toString(),
      );
      final receipt = RealtimeEvent.create(
        type: RealtimeEventType.receipt,
        payload: {'taskId': taskId, 'ok': false, 'error': e.toString()},
      );
      await _api.post(
        task.peerFingerprint,
        '/api/v1/transfer/receipt',
        body: {'taskId': taskId, 'ok': false, 'error': e.toString()},
      );
      _hub.sendTo(task.peerFingerprint, receipt);
      _notify();
      rethrow;
    }
  }

  /// 本机作为发送方：对端回执 HTTP 入口。
  Future<void> onReceiptHttp({
    required String fromPeer,
    required String taskId,
    required bool ok,
    String? error,
  }) async {
    final task = await _tasks.findById(taskId);
    if (task == null) return;
    if (task.peerFingerprint != fromPeer) return;
    await _tasks.updateState(
      taskId,
      ok ? TransferTaskState.done : TransferTaskState.failed,
      errorMessage: error,
    );
    _notify();
  }

  /// 本机作为接收方：对端 POST 聊天落库。
  Future<void> onChatHttp({
    required String fromPeer,
    required String id,
    required String text,
    required int createdAtMs,
  }) async {
    if (await _chat.findById(id) != null) return;
    await _chat.save(
      ChatMessage(
        id: id,
        peerFingerprint: fromPeer,
        direction: ChatDirection.inbound,
        kind: ChatMessageKind.text,
        body: text,
        createdAtMs: createdAtMs,
      ),
    );
    _notify();
  }

  /// TTL 清扫：过期 offered → expired。
  Future<int> expireOffers() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final offers = await _tasks.listOffers(state: TransferTaskState.offered);
    var n = 0;
    for (final t in offers) {
      final ttl = t.ttlExpireAtMs;
      if (ttl != null && now > ttl) {
        await _tasks.updateState(t.id, TransferTaskState.expired);
        n++;
      }
    }
    if (n > 0) _notify();
    return n;
  }

  Future<void> dispose() async {
    await _changes.close();
  }
}
