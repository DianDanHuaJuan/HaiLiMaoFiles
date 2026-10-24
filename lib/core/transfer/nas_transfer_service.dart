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
///
/// 底栏 / 上传条只认本进程 [liveTaskIds]；库表仅作持久化，冷启动会一刀切收尾非终态 NAS 任务。
class NasTransferService {
  NasTransferService({
    required Future<TransferTaskStore> Function() tasks,
    required PeerApiClient api,
    required ShareWriter writer,
    MediaScanner? mediaScanner,
  })  : _tasksFn = tasks,
        _api = api,
        _writer = writer,
        _scanner = mediaScanner ?? MediaScanner();

  final Future<TransferTaskStore> Function() _tasksFn;
  final PeerApiClient _api;
  final ShareWriter _writer;
  final MediaScanner _scanner;

  final List<void Function()> _listeners = [];

  Future<TransferTaskStore> get _tasks => _tasksFn();

  static const _maxConcurrent = 2;
  int _active = 0;
  final List<String> _pendingIds = [];
  final Set<String> _runningIds = {};
  final Map<String, int> _liveBytes = {};
  var _coldStartDone = false;
  Future<void>? _coldStartFuture;

  /// 当前这一波下载（从空队列入队开始）的成败统计，供底栏解释「下载完成」文案。
  var _batchDlOk = 0;
  var _batchDlFail = 0;
  final List<String> _batchFailReasons = [];

  /// 本进程正在排队或执行的任务 id（底栏唯一数据源）。
  List<String> get liveTaskIds => [..._runningIds, ..._pendingIds];

  bool get hasLiveTasks => _runningIds.isNotEmpty || _pendingIds.isNotEmpty;

  Map<String, Object?> batchDownloadStats() => {
        'ok': _batchDlOk,
        'fail': _batchDlFail,
        'reasons': _batchFailReasons.take(6).join(' || '),
      };

  Map<String, Object?> get _queueSnap => {
        'pending': _pendingIds.length,
        'running': _runningIds.length,
        'activeSlots': _active,
        'listeners': _listeners.length,
        'liveIds': liveTaskIds.take(6).join(','),
        'batchOk': _batchDlOk,
        'batchFail': _batchDlFail,
      };

  void _noteDlOk(String taskId) {
    _batchDlOk++;
    AppLogger.log(
      'batch.dlOk',
      scope: 'multidl',
      details: {'taskId': taskId, ...batchDownloadStats()},
    );
  }

  void _noteDlFail(String taskId, Object error) {
    _batchDlFail++;
    final reason = '$taskId: $error';
    if (_batchFailReasons.length < 8) _batchFailReasons.add(reason);
    AppLogger.log(
      'batch.dlFail',
      scope: 'multidl',
      details: {
        'taskId': taskId,
        'error': '$error',
        ...batchDownloadStats(),
      },
    );
  }

  void addListener(void Function() listener) {
    if (!_listeners.contains(listener)) _listeners.add(listener);
    AppLogger.log(
      'listener.add',
      scope: 'multidl',
      details: {'count': _listeners.length},
    );
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
    AppLogger.log(
      'listener.remove',
      scope: 'multidl',
      details: {'count': _listeners.length},
    );
  }

  void _notify({String reason = ''}) {
    AppLogger.log(
      'notify',
      scope: 'multidl',
      details: {
        'reason': reason,
        ..._queueSnap,
      },
    );
    for (final cb in List<void Function()>.of(_listeners)) {
      cb();
    }
  }

  /// 冷启动一次性：库内残留的 NAS 上下载非终态全部标失败，避免底栏/列表挂尸。
  Future<void> ensureColdStartCleanup() {
    return _coldStartFuture ??= () async {
      if (_coldStartDone) return;
      _coldStartDone = true;
      AppLogger.log('coldStart.begin', scope: 'multidl');
      try {
        final n = await (await _tasks).abandonInFlightNasTransfers();
        AppLogger.log(
          'coldStart.abandonNas',
          scope: 'multidl',
          details: {'count': n},
        );
        if (n > 0) _notify(reason: 'coldStart.abandon');
      } catch (e) {
        AppLogger.log('coldStart.abandonNas fail', scope: 'multidl', error: e);
      }
    }();
  }

  /// 供 UI 读取：live 任务 + 内存进度覆盖。
  Future<List<TransferTask>> snapshotLiveTasks() async {
    await ensureColdStartCleanup();
    final store = await _tasks;
    final ids = liveTaskIds;
    final out = <TransferTask>[];
    final skipped = <String>[];
    for (final id in ids) {
      final task = await store.findById(id);
      if (task == null) {
        skipped.add('$id:missing');
        continue;
      }
      if (task.isTerminal) {
        skipped.add('$id:${task.state.name}');
        continue;
      }
      final bytes = _liveBytes[id];
      out.add(
        bytes == null || bytes == task.bytesTransferred
            ? task
            : task.copyWith(bytesTransferred: bytes),
      );
    }
    AppLogger.log(
      'snapshotLive',
      scope: 'multidl',
      details: {
        'idCount': ids.length,
        'visible': out.length,
        'skipped': skipped.take(8).join('|'),
        'visibleNames': out.take(6).map((t) => '${t.fileName}:${t.state.name}').join(','),
        ..._queueSnap,
      },
    );
    return out;
  }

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
    await ensureColdStartCleanup();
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
    AppLogger.log(
      'enqueue.download',
      scope: 'multidl',
      details: {
        'taskId': id,
        'fileName': fileName,
        'size': sizeBytes,
        'rootId': rootId,
        'path': relativePath,
        ..._queueSnap,
      },
    );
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
    await ensureColdStartCleanup();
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
    AppLogger.log(
      'enqueue.upload',
      scope: 'multidl',
      details: {
        'taskId': id,
        'fileName': fileName,
        'size': sizeBytes,
        ..._queueSnap,
      },
    );
    _schedule(id);
    return id;
  }

  void _schedule(String id) {
    final startingBatch = _pendingIds.isEmpty && _runningIds.isEmpty;
    if (startingBatch) {
      _batchDlOk = 0;
      _batchDlFail = 0;
      _batchFailReasons.clear();
      AppLogger.log('batch.reset', scope: 'multidl', details: {'firstTaskId': id});
    }
    _pendingIds.add(id);
    AppLogger.log(
      'queue.schedule',
      scope: 'multidl',
      details: {'taskId': id, 'startingBatch': startingBatch, ..._queueSnap},
    );
    _notify(reason: 'schedule:$id');
    _pump();
  }

  void _pump() {
    while (_active < _maxConcurrent && _pendingIds.isNotEmpty) {
      final id = _pendingIds.removeAt(0);
      _runningIds.add(id);
      _active++;
      AppLogger.log(
        'queue.pump.start',
        scope: 'multidl',
        details: {'taskId': id, ..._queueSnap},
      );
      _notify(reason: 'pump.start:$id');
      unawaited(() async {
        try {
          await _run(id);
        } finally {
          _runningIds.remove(id);
          _liveBytes.remove(id);
          _active--;
          AppLogger.log(
            'queue.pump.end',
            scope: 'multidl',
            details: {'taskId': id, ..._queueSnap},
          );
          _notify(reason: 'pump.end:$id');
          _pump();
        }
      }());
    }
  }

  Future<void> _run(String id) async {
    final task = await (await _tasks).findById(id);
    if (task == null || task.isTerminal) {
      AppLogger.log(
        'run.skip',
        scope: 'multidl',
        details: {
          'taskId': id,
          'missing': task == null,
          'state': task?.state.name,
          'error': task?.errorMessage,
        },
      );
      return;
    }
    if (task.type == TransferTaskType.nasDownload) {
      await _runDownload(task);
    } else if (task.type == TransferTaskType.nasUpload) {
      await _runUpload(task);
    }
  }

  Future<void> _runDownload(TransferTask task) async {
    final store = await _tasks;
    final latest = await store.findById(task.id);
    if (latest == null || latest.isTerminal) {
      AppLogger.log(
        'download.skip',
        scope: 'multidl',
        details: {
          'taskId': task.id,
          'missing': latest == null,
          'state': latest?.state.name,
          'error': latest?.errorMessage,
        },
      );
      return;
    }
    final remote = decodeRemotePath(task.remotePath);
    if (remote == null) {
      AppLogger.log(
        'download.badRemote',
        scope: 'multidl',
        details: {'taskId': task.id, 'raw': task.remotePath},
      );
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '无效远程路径',
      );
      _notify(reason: 'download.badRemote');
      return;
    }

    AppLogger.log(
      'download.start',
      scope: 'multidl',
      details: {
        'taskId': task.id,
        'fileName': task.fileName,
        'size': task.sizeBytes,
        'rootId': remote.rootId,
        'path': remote.path,
      },
    );
    await store.updateState(task.id, TransferTaskState.transferring);
    _notify(reason: 'download.transferring');
    await TransferKeepAlive.start(title: '正在下载', text: task.fileName);

    try {
      AppLogger.log(
        'download.openSink',
        scope: 'multidl',
        details: {'taskId': task.id, 'fileName': task.fileName},
      );
      final opened = await _writer.openWriteSink(
        preferredFileName: task.fileName,
        expectedLength: task.sizeBytes > 0 ? task.sizeBytes : null,
        relativeDir: ShareReceivePaths.relativeDirFor(fileName: task.fileName),
      );
      await opened.sink.close();
      final dest = File(opened.result.absolutePath);
      AppLogger.log(
        'download.destReady',
        scope: 'multidl',
        details: {
          'taskId': task.id,
          'localPath': dest.path,
          'exists': await dest.exists(),
        },
      );
      await store.updateState(
        task.id,
        TransferTaskState.transferring,
        localPath: dest.path,
        bytesTransferred: 0,
      );
      _liveBytes[task.id] = 0;
      _notify(reason: 'download.destReady');

      var lastReported = 0;
      var progressLogs = 0;
      final downloaded = await _api.downloadToFile(
        task.peerFingerprint,
        NasApiPaths.filesContent,
        destFile: dest,
        query: {
          'rootId': remote.rootId,
          'path': remote.path,
        },
        onBytes: (n) {
          if (n - lastReported < 256 * 1024) return;
          lastReported = n;
          _liveBytes[task.id] = n;
          progressLogs++;
          if (progressLogs <= 2 || progressLogs % 8 == 0) {
            AppLogger.log(
              'download.progress',
              scope: 'multidl',
              details: {
                'taskId': task.id,
                'bytes': n,
                'size': task.sizeBytes,
                '#': progressLogs,
              },
            );
          }
          _notify(reason: 'download.progress');
          unawaited(
            store.updateState(
              task.id,
              TransferTaskState.transferring,
              bytesTransferred: n,
              localPath: dest.path,
            ),
          );
        },
      );
      if (downloaded == null) {
        AppLogger.log(
          'download.nullFromApi',
          scope: 'multidl',
          details: {
            'taskId': task.id,
            'fileName': task.fileName,
            'localPath': dest.path,
            'fileLenAfter': await dest.length(),
            'note': 'downloadToFile 返回 null，详见同 scope 的 downloadToFile.null',
          },
        );
        throw const AppException(code: 'download', message: '下载失败');
      }
      final fileLen = await dest.length();
      await _scanner.scanPath(dest.path);
      _liveBytes[task.id] = downloaded;
      await store.updateState(
        task.id,
        TransferTaskState.done,
        bytesTransferred: downloaded,
        localPath: dest.path,
      );
      _noteDlOk(task.id);
      AppLogger.log(
        'download.done',
        scope: 'multidl',
        details: {
          'taskId': task.id,
          'fileName': task.fileName,
          'bytes': downloaded,
          'fileLen': fileLen,
          'localPath': dest.path,
        },
      );
      _notify(reason: 'download.done');
    } catch (e) {
      _noteDlFail(task.id, e);
      AppLogger.log(
        'download.fail',
        scope: 'multidl',
        error: e,
        details: {
          'taskId': task.id,
          'fileName': task.fileName,
          'errorType': e.runtimeType.toString(),
        },
      );
      AppLogger.log('nas download failed: $e', scope: 'nas');
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '$e',
      );
      _notify(reason: 'download.fail');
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
      _notify(reason: 'upload.noPath');
      return;
    }
    final file = File(local);
    if (!await file.exists()) {
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '本地文件不存在',
      );
      _notify(reason: 'upload.missingFile');
      return;
    }

    await store.updateState(task.id, TransferTaskState.transferring);
    _liveBytes[task.id] = 0;
    _notify(reason: 'upload.transferring');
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
      _liveBytes[task.id] = bytes.length;
      await store.updateState(
        task.id,
        TransferTaskState.done,
        bytesTransferred: bytes.length,
      );
      AppLogger.log(
        'upload.done',
        scope: 'multidl',
        details: {'taskId': task.id, 'bytes': bytes.length},
      );
      _notify(reason: 'upload.done');
    } catch (e) {
      AppLogger.log('nas upload failed: $e', scope: 'nas');
      await store.updateState(
        task.id,
        TransferTaskState.failed,
        errorMessage: '$e',
      );
      _notify(reason: 'upload.fail');
    } finally {
      await TransferKeepAlive.stop();
    }
  }
}
