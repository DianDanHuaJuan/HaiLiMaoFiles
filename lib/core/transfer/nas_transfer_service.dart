import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../common/app_exception.dart';
import '../common/app_logger.dart';
import '../network/peer_api_client.dart';
import '../protocol/nas_api_paths.dart';
import '../storage/media_scanner.dart';
import '../storage/share_receive_paths.dart';
import '../storage/share_writer.dart';
import '../task/transfer_task.dart';
import '../task/transfer_task_store.dart';
import 'transfer_keep_alive.dart';

/// NAS 上传 / 下载任务编排（阶段 F）。
class NasTransferService {
  NasTransferService({
    required Future<TransferTaskStore> Function() tasks,
    required PeerApiClient api,
    required ShareWriter writer,
    MediaScanner? mediaScanner,
    void Function()? onChanged,
  })  : _tasksFn = tasks,
        _api = api,
        _writer = writer,
        _scanner = mediaScanner ?? MediaScanner(),
        _onChanged = onChanged;

  final Future<TransferTaskStore> Function() _tasksFn;
  final PeerApiClient _api;
  final ShareWriter _writer;
  final MediaScanner _scanner;
  void Function()? _onChanged;

  Future<TransferTaskStore> get _tasks => _tasksFn();

  static const _maxConcurrent = 2;
  int _active = 0;
  final List<String> _pendingIds = [];

  void setOnChanged(void Function()? cb) => _onChanged = cb;

  void _notify() => _onChanged?.call();

  String _newId(String prefix) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final r = Random().nextInt(0xFFFFFF).toRadixString(16);
    return '${prefix}_${now}_$r';
  }

  static String encodeRemotePath({
    required String rootId,
    required String relativePath,
  }) =>
      jsonEncode({'rootId': rootId, 'path': relativePath});

  static ({String rootId, String path})? decodeRemotePath(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final rootId = m['rootId'] as String? ?? '';
      final path = m['path'] as String? ?? '';
      if (rootId.isEmpty || path.isEmpty) return null;
      return (rootId: rootId, path: path);
    } catch (_) {
      return null;
    }
  }

  /// 从对端下载到本机共享根。
  Future<String> enqueueDownload({
    required String peerFingerprint,
    required String rootId,
    required String relativePath,
    required String fileName,
    int sizeBytes = 0,
  }) async {
    final id = _newId('nasdl');
    final now = DateTime.now().millisecondsSinceEpoch;
    final task = TransferTask(
      id: id,
      type: TransferTaskType.nasDownload,
      state: TransferTaskState.accepted,
      peerFingerprint: peerFingerprint,
      fileName: fileName,
      sizeBytes: sizeBytes,
      createdAtMs: now,
      updatedAtMs: now,
      remotePath: encodeRemotePath(rootId: rootId, relativePath: relativePath),
    );
    await (await _tasks).upsert(task);
    _notify();
    _schedule(id);
    return id;
  }

  /// 上传本机文件到对端共享根。
  Future<String> enqueueUpload({
    required String peerFingerprint,
    required String localPath,
    required String fileName,
    int sizeBytes = 0,
    String? rootId,
    String directory = '',
  }) async {
    final id = _newId('nasul');
    final now = DateTime.now().millisecondsSinceEpoch;
    final task = TransferTask(
      id: id,
      type: TransferTaskType.nasUpload,
      state: TransferTaskState.accepted,
      peerFingerprint: peerFingerprint,
      fileName: fileName,
      sizeBytes: sizeBytes,
      createdAtMs: now,
      updatedAtMs: now,
      localPath: localPath,
      remotePath: rootId == null || rootId.isEmpty
          ? null
          : jsonEncode({
              'rootId': rootId,
              'dir': directory,
            }),
    );
    await (await _tasks).upsert(task);
    _notify();
    _schedule(id);
    return id;
  }

  void _schedule(String id) {
    _pendingIds.add(id);
    _pump();
  }

  void _pump() {
    while (_active < _maxConcurrent && _pendingIds.isNotEmpty) {
      final id = _pendingIds.removeAt(0);
      _active++;
      unawaited(() async {
        try {
          await _run(id);
        } finally {
          _active--;
          _pump();
        }
      }());
    }
  }

  Future<void> _run(String id) async {
    final task = await (await _tasks).findById(id);
    if (task == null || task.isTerminal) return;
    if (task.type == TransferTaskType.nasDownload) {
      await _runDownload(task);
    } else if (task.type == TransferTaskType.nasUpload) {
      await _runUpload(task);
    }
  }

  Future<void> _runDownload(TransferTask task) async {
    final store = await _tasks;
    final latest = await store.findById(task.id);
    if (latest == null || latest.isTerminal) return;
    final remote = decodeRemotePath(task.remotePath);
    if (remote == null) {
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '无效远程路径',
      );
      _notify();
      return;
    }

    await store.updateState(task.id, TransferTaskState.transferring);
    _notify();
    await TransferKeepAlive.start(title: '正在下载', text: task.fileName);

    try {
      final opened = await _writer.openWriteSink(
        preferredFileName: task.fileName,
        expectedLength: task.sizeBytes > 0 ? task.sizeBytes : null,
        relativeDir: ShareReceivePaths.relativeDirFor(fileName: task.fileName),
      );
      await opened.sink.close();
      final dest = File(opened.result.absolutePath);
      await store.updateState(
        task.id,
        TransferTaskState.transferring,
        localPath: dest.path,
        bytesTransferred: 0,
      );

      var lastReported = 0;
      final downloaded = await _api.downloadToFile(
        task.peerFingerprint,
        NasApiPaths.filesContent,
        destFile: dest,
        query: {
          'rootId': remote.rootId,
          'path': remote.path,
        },
        onBytes: (n) {
          if (n - lastReported >= 256 * 1024) {
            lastReported = n;
            unawaited(
              store.updateState(
                task.id,
                TransferTaskState.transferring,
                bytesTransferred: n,
                localPath: dest.path,
              ),
            );
            _notify();
          }
        },
      );
      if (downloaded == null) {
        throw const AppException(code: 'download', message: '下载失败');
      }
      await _scanner.scanPath(dest.path);
      await store.updateState(
        task.id,
        TransferTaskState.done,
        bytesTransferred: downloaded,
        localPath: dest.path,
      );
      _notify();
    } catch (e) {
      AppLogger.log('nas download failed: $e', scope: 'nas');
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '$e',
      );
      _notify();
    } finally {
      await TransferKeepAlive.stop();
    }
  }

  ({String rootId, String dir})? _uploadTarget(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final rootId = map['rootId'] as String? ?? '';
      if (rootId.isEmpty) return null;
      return (rootId: rootId, dir: map['dir'] as String? ?? '');
    } catch (_) {
      return null;
    }
  }

  Future<void> _runUpload(TransferTask task) async {
    final store = await _tasks;
    final local = task.localPath;
    if (local == null || local.isEmpty) {
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '缺少本地路径',
      );
      _notify();
      return;
    }
    final file = File(local);
    if (!await file.exists()) {
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '本地文件不存在',
      );
      _notify();
      return;
    }

    await store.updateState(task.id, TransferTaskState.transferring);
    _notify();
    await TransferKeepAlive.start(title: '正在上传', text: task.fileName);

    try {
      final bytes = await file.readAsBytes();
      await store.updateState(
        task.id,
        TransferTaskState.transferring,
        bytesTransferred: 0,
      );
      final placed = _uploadTarget(task.remotePath);
      final response = await _api.putBytes(
        task.peerFingerprint,
        NasApiPaths.filesUpload,
        bytes: bytes,
        query: {
          'name': p.basename(task.fileName),
          if (placed != null) 'rootId': placed.rootId,
          if (placed != null) 'dir': placed.dir,
        },
      );
      if (response == null) {
        throw const AppException(code: 'upload', message: '上传失败');
      }
      await store.updateState(
        task.id,
        TransferTaskState.done,
        bytesTransferred: bytes.length,
      );
      _notify();
    } catch (e) {
      AppLogger.log('nas upload failed: $e', scope: 'nas');
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '$e',
      );
      _notify();
    } finally {
      await TransferKeepAlive.stop();
    }
  }
}
