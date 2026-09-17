import 'package:sqflite/sqflite.dart';

import '../pairing/pairing_services.dart' show PeerWriter;
import 'peer.dart';

/// peers 表 CRUD + 指纹查询（doc/02 core/identity：peer_repository，
/// 接口+实现同文件——feature 小时允许合并）。
///
/// 信任模型核心（决策 #2/#9）：指纹在表内 → 信任；删行 → 吊销。
class PeerRepository implements PeerWriter {
  static const table = 'peers';

  final Database Function() db;

  PeerRepository({required this.db});

  Future<void> createTable(Database database) async {
    // v1 原始结构（不含 secret；v2 迁移加列——迁移演进保持历史原样）
    await database.execute('''
      CREATE TABLE $table (
        fingerprint TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        model TEXT NOT NULL,
        paired_at INTEGER NOT NULL,
        last_seen_address TEXT
      )
    ''');
  }

  /// v2：加 secret 列（Bearer 共享密钥，hex 存储）。
  Future<void> addSecretColumn(Database database) async {
    await database.execute(
      "ALTER TABLE $table ADD COLUMN secret TEXT NOT NULL DEFAULT ''",
    );
  }

  /// upsert：enroll 成功后写入（重复配对刷新名字/地址/secret，不重复建行）。
  @override
  Future<void> upsert(Peer peer) async {
    await db().insert(
      table,
      peer.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 指纹查询（认证中间件热路径）。
  Future<Peer?> findByFingerprint(String fingerprint) async {
    final rows = await db().query(
      table,
      where: 'fingerprint = ?',
      whereArgs: [fingerprint],
      limit: 1,
    );
    return rows.isEmpty ? null : Peer.fromMap(rows.first);
  }

  Future<List<Peer>> getAll() async {
    final rows = await db().query(table, orderBy: 'paired_at DESC');
    return rows.map(Peer.fromMap).toList();
  }

  Future<void> rename(String fingerprint, String newName) async {
    await db().update(
      table,
      {'name': newName},
      where: 'fingerprint = ?',
      whereArgs: [fingerprint],
    );
  }

  /// 更新最近地址（announce / enroll 回写）。
  Future<void> updateLastSeenAddress(
    String fingerprint,
    String address,
  ) async {
    await db().update(
      table,
      {'last_seen_address': address},
      where: 'fingerprint = ?',
      whereArgs: [fingerprint],
    );
  }

  /// 删除 = 吊销（doc/01 §六：删行即断）。
  Future<void> revoke(String fingerprint) async {
    await db().delete(
      table,
      where: 'fingerprint = ?',
      whereArgs: [fingerprint],
    );
  }
}
