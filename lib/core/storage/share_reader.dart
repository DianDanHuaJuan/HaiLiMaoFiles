import 'dart:io';

import 'package:path/path.dart' as p;

import 'storage_root.dart';
import 'storage_root_store.dart';

/// 共享区只读列举（当前根 ∪ 历史 path 根；SAF 列举阶段 4）。
class ShareReader {
  ShareReader({required StorageRootStore rootStore}) : _roots = rootStore;

  final StorageRootStore _roots;

  /// 联合列举文件名（不去重路径；同名可能来自不同根）。
  Future<List<ShareEntry>> listFiles({bool includeHistory = true}) async {
    final current = await _roots.ensureCurrent();
    final roots = <StorageRoot>[current];
    if (includeHistory) {
      roots.addAll(await _roots.historyRoots());
    }

    final out = <ShareEntry>[];
    for (final root in roots) {
      if (root.revoked || root.kind != StorageRootKind.path) continue;
      final dir = Directory(root.uriOrPath);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final stat = await entity.stat();
        out.add(
          ShareEntry(
            rootId: root.id,
            rootDisplayName: root.displayName,
            fileName: name,
            absolutePath: entity.path,
            sizeBytes: stat.size,
            modifiedAtMs: stat.modified.millisecondsSinceEpoch,
          ),
        );
      }
    }
    out.sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
    return out;
  }
}

class ShareEntry {
  const ShareEntry({
    required this.rootId,
    required this.rootDisplayName,
    required this.fileName,
    required this.absolutePath,
    required this.sizeBytes,
    required this.modifiedAtMs,
  });

  final String rootId;
  final String rootDisplayName;
  final String fileName;
  final String absolutePath;
  final int sizeBytes;
  final int modifiedAtMs;
}
