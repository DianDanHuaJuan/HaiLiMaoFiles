import 'package:sqflite/sqflite.dart';

import '../database/migration_registry.dart';
import 'peer_repository.dart';

/// identity 表族迁移注册（doc/01 §五：集中版本号，feature 自注册）。
///
/// v1：peers 表（阶段 1）。
/// v2：peers.secret 列（局域网轻量认证：配对时交换的 Bearer 共享密钥，
///     旧记录空串 = 需重新配对，零兼容原则）。后续 identity 新表在此追加递增版本。
const identityMigrations = <SchemaMigration>[
  SchemaMigration(
    version: 1,
    feature: 'identity',
    up: _createPeers,
  ),
  SchemaMigration(
    version: 2,
    feature: 'identity',
    up: _addPeerSecret,
  ),
];

Future<void> _createPeers(Database db) async {
  final repository = PeerRepository(db: () => db);
  await repository.createTable(db);
}

Future<void> _addPeerSecret(Database db) async {
  final repository = PeerRepository(db: () => db);
  await repository.addSecretColumn(db);
}
