import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../common/app_logger.dart';
import 'migration_registry.dart';

/// Single SQLite database (app.db) backing all features
/// (doc/01 §五: one database, one source of truth).
///
/// Phase 0: empty migration set; features register their
/// SchemaMigration scripts via MigrationRegistry in later phases.
class AppDatabase {
  static const String _dbName = 'app.db';

  Database? _database;

  Future<Database> get database async {
    return _database ??= await _initDatabase();
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final version = MigrationRegistry.currentVersion;

    return openDatabase(
      p.join(dbPath, _dbName),
      version: version,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onConfigure: _onConfigure,
    );
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  Future<void> _onCreate(Database db, int version) async {
    for (final migration in MigrationRegistry.migrations) {
      await _run(db, migration);
    }
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    for (final migration in MigrationRegistry.migrations) {
      if (migration.version > oldVersion) {
        await _run(db, migration);
      }
    }
  }

  Future<void> _run(Database db, SchemaMigration migration) async {
    AppLogger.log(
      'Applying schema v${migration.version}',
      scope: 'database',
      details: {'feature': migration.feature},
    );
    await migration.up(db);
  }

  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }
}
