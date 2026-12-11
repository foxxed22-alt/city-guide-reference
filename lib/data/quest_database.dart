import 'package:path/path.dart' as path;
import 'package:sqflite_common/sqlite_api.dart';

import 'quest_api.dart';

class QuestDatabase {
  QuestDatabase(
    this.factory,
    this.file, {
    this.seed = const [],
    this.version = 3,
  });

  final DatabaseFactory factory;
  final String file;
  final List<Json> seed;
  final int version;
  Future<Database>? _opening;

  static Future<QuestDatabase> inDataDirectory(
    DatabaseFactory factory, {
    List<Json> seed = const [],
    int version = 3,
    String databaseName = 'city_quest.db',
  }) async => QuestDatabase(
    factory,
    path.join(await factory.getDatabasesPath(), databaseName),
    seed: seed,
    version: version,
  );

  Future<Database> get db => _opening ??= _open();

  Future<Database> _open() async {
    try {
      return await factory.openDatabase(
        file,
        options: OpenDatabaseOptions(
          version: version,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, version) async {
            await db.execute(_routes);
            for (final route in seed) {
              await db.insert('routes', routeRow(route));
            }
            if (version >= 2) await db.execute(_checkpoints);
            if (version >= 3) await db.execute(_snapshots);
          },
          onUpgrade: (db, old, target) async {
            if (old < 2 && target >= 2) await db.execute(_checkpoints);
            if (old < 3 && target >= 3) await db.execute(_snapshots);
          },
        ),
      );
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }

  static const _routes = '''
CREATE TABLE routes (
  id TEXT PRIMARY KEY NOT NULL,
  title TEXT NOT NULL CHECK(length(trim(title)) BETWEEN 1 AND 120),
  district TEXT NOT NULL CHECK(length(trim(district)) BETWEEN 1 AND 80),
  difficulty TEXT NOT NULL CHECK(difficulty IN ('easy', 'medium', 'hard')),
  estimated_minutes INTEGER CHECK(estimated_minutes IS NULL OR
    (typeof(estimated_minutes) = 'integer' AND estimated_minutes > 0))
)''';

  static const _checkpoints = '''
CREATE TABLE checkpoints (
  id TEXT PRIMARY KEY NOT NULL,
  route_id TEXT NOT NULL REFERENCES routes(id) ON DELETE CASCADE,
  position INTEGER NOT NULL CHECK(typeof(position) = 'integer' AND position > 0),
  title TEXT NOT NULL,
  hint TEXT NOT NULL,
  UNIQUE (route_id, position)
)''';

  static const _snapshots = '''
CREATE TABLE route_snapshots (
  user_id TEXT NOT NULL,
  route_id TEXT NOT NULL,
  snapshot_json TEXT NOT NULL,
  received_at_utc TEXT NOT NULL,
  PRIMARY KEY (user_id, route_id)
)''';

  static Json routeRow(Json route) => {
    'id': route['id'],
    'title': route['title'],
    'district': route['district'],
    'difficulty': route['difficulty'],
    'estimated_minutes': route['estimated_minutes'],
  };

  Future<List<Json>> list() async =>
      (await db).query('routes', orderBy: 'rowid ASC');

  Future<Json?> get(String id) async {
    final rows = await (await db).query(
      'routes',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return {
      ...rows.single,
      'checkpoints': version >= 2 ? await checkpoints(id) : <Json>[],
    };
  }

  Future<List<Json>> checkpoints(String id) async => (await db).query(
    'checkpoints',
    where: 'route_id = ?',
    whereArgs: [id],
    orderBy: 'position',
  );

  Future<void> addCheckpoint(Json row) async {
    await (await db).insert('checkpoints', row);
  }

  Future<void> create(Json route) async {
    await (await db).insert('routes', routeRow(route));
  }

  Future<void> update(Json route) async {
    final count = await (await db).update(
      'routes',
      routeRow(route),
      where: 'id = ?',
      whereArgs: [route['id']],
    );
    if (count != 1) {
      throw const QuestApiError('Маршрут не найден.', status: 404);
    }
  }

  Future<void> delete(String id) async {
    final count = await (await db).delete(
      'routes',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count != 1) {
      throw const QuestApiError('Маршрут не найден.', status: 404);
    }
  }

  Future<void> saveSnapshot(
    String user,
    String route,
    String payload,
    DateTime received,
  ) async {
    await (await db).insert('route_snapshots', {
      'user_id': user,
      'route_id': route,
      'snapshot_json': payload,
      'received_at_utc': received.toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Json?> getSnapshot(String user, String route) async {
    final rows = await (await db).query(
      'route_snapshots',
      where: 'user_id = ? AND route_id = ?',
      whereArgs: [user, route],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> deleteSnapshot(String user, String route) async {
    await (await db).delete(
      'route_snapshots',
      where: 'user_id = ? AND route_id = ?',
      whereArgs: [user, route],
    );
  }

  Future<void> deleteUserSnapshots(String user) async {
    await (await db).delete(
      'route_snapshots',
      where: 'user_id = ?',
      whereArgs: [user],
    );
  }
}
