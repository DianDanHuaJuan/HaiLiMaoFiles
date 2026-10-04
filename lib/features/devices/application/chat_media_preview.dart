import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/file_provider/file_entry.dart';
import '../../../core/task/transfer_task.dart';
import '../domain/entities/chat_message.dart';

/// 互传任务 → 本机 [FileEntry]（聊天预览走同一套画廊，不另起 UI）。
FileEntry? fileEntryFromTransferTask(TransferTask task) {
  final path = task.localPath;
  if (path == null || path.isEmpty) return null;
  final name = task.fileName.isNotEmpty ? task.fileName : p.basename(path);
  return FileEntry(
    name: name,
    relativePath: path,
    rootId: 'chat',
    rootDisplayName: '聊天',
    isDirectory: false,
    sizeBytes: task.sizeBytes,
    modifiedAtMs: task.updatedAtMs ?? task.createdAtMs,
    absolutePath: path,
  );
}

bool isChatMediaPreviewable(TransferTask? task) {
  if (task == null) return false;
  final entry = fileEntryFromTransferTask(task);
  if (entry == null || (!entry.isImage && !entry.isVideo)) return false;
  final path = entry.absolutePath;
  if (path == null || path.isEmpty) return false;
  return File(path).existsSync();
}

/// 本会话内可预览媒体（出站源文件 / 入站已落盘），供画廊邻页滑动。
List<FileEntry> chatSessionMediaEntries({
  required List<ChatMessage> messages,
  required Map<String, TransferTask> tasksById,
}) {
  final seen = <String>{};
  final out = <FileEntry>[];
  for (final m in messages) {
    if (m.kind != ChatMessageKind.offer) continue;
    final task = tasksById[m.body];
    if (!isChatMediaPreviewable(task)) continue;
    final entry = fileEntryFromTransferTask(task!)!;
    final key = entry.absolutePath!;
    if (!seen.add(key)) continue;
    out.add(entry);
  }
  return out;
}
