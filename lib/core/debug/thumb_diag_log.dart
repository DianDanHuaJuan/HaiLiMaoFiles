import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../storage/backup_category.dart';
import '../storage/storage_root_store.dart';

/// 缩略图排障日志：不依赖 USB / Logcat。
///
/// - 内存环形缓冲，诊断页可即时查看
/// - 报告写入共享根「其他/」，另一台手机经 NAS 可下载
abstract final class ThumbDiagLog {
  static const _maxLines = 500;

  static final List<String> _lines = [];
  static final _controller = StreamController<void>.broadcast();
  static Future<void>? _writeChain;
  static String? lastReportPath;

  /// 诊断页开启后，缩略图路径会写入埋点；平时关闭以免刷屏。
  static var enabled = false;

  static Stream<void> get updates => _controller.stream;

  static List<String> snapshot() => List.unmodifiable(_lines);

  static void clear() {
    _lines.clear();
    _controller.add(null);
  }

  static void log(String message, [Map<String, Object?> details = const {}]) {
    final ts = DateTime.now().toIso8601String();
    final detail = details.isEmpty
        ? ''
        : ' ${details.entries.map((e) => '${e.key}=${e.value}').join(' ')}';
    final line = '[$ts] $message$detail';
    _lines.add(line);
    while (_lines.length > _maxLines) {
      _lines.removeAt(0);
    }
    _controller.add(null);
    _writeChain =
        (_writeChain ?? Future<void>.value()).then((_) => _append(line));
  }

  /// 导出完整报告到共享根「其他」目录，返回绝对路径。
  static Future<String?> flushReport({
    required StorageRootStore roots,
    String title = 'thumb_diag_report',
  }) async {
    try {
      final root = await roots.ensureCurrent();
      final dir = Directory(
        p.join(root.uriOrPath, BackupCategory.other.folderName),
      );
      await dir.create(recursive: true);
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final file = File(p.join(dir.path, '${title}_$stamp.txt'));
      final body = StringBuffer()
        ..writeln('DiuBangWenJian thumbnail diagnostic')
        ..writeln('generated=$stamp')
        ..writeln('root=${root.uriOrPath}')
        ..writeln('---')
        ..writeln(_lines.join('\n'));
      await file.writeAsString(body.toString(), flush: true);
      lastReportPath = file.path;
      log('REPORT_WRITTEN', {'path': file.path});
      return file.path;
    } catch (e) {
      log('REPORT_WRITE_FAIL', {'error': '$e'});
      return null;
    }
  }

  static Future<void> _append(String line) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File(p.join(docs.path, 'thumb_diag.log'));
      await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }
}
