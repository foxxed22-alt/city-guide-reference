import 'dart:convert';

import '../session/quest_session.dart';
import 'quest_api.dart';
import 'quest_database.dart';

class StaleSnapshot implements Exception {
  const StaleSnapshot();
}

class RouteSnapshot {
  RouteSnapshot._(this.payload, this.receivedAt, this.isCached);

  factory RouteSnapshot.parse(
    Json payload,
    String id,
    DateTime received, {
    bool cached = false,
  }) {
    final route = jsonObject(payload['route']);
    final progress = jsonObject(payload['progress']);
    if (jsonString(route, 'id') != id ||
        jsonString(progress, 'route_id') != id) {
      throw const FormatException('Идентификаторы снимка не совпадают.');
    }
    jsonString(route, 'title');
    jsonString(route, 'district');
    if (!const {'easy', 'medium', 'hard'}.contains(route['difficulty'])) {
      throw const FormatException('Сложность в снимке повреждена.');
    }
    final minutes = route['estimated_minutes'];
    if (minutes != null && (minutes is! int || minutes <= 0)) {
      throw const FormatException('Длительность в снимке повреждена.');
    }
    final points = route['checkpoints'];
    if (points is! List) {
      throw const FormatException('В снимке нет списка точек.');
    }
    final ids = <String>{};
    for (final item in points) {
      final point = jsonObject(item);
      if (!ids.add(jsonString(point, 'id'))) {
        throw const FormatException('Найдены повторяющиеся точки.');
      }
      jsonString(point, 'title');
      if (point['hint'] is! String) {
        throw const FormatException('Подсказка повреждена.');
      }
    }
    final completed = progress['completed_checkpoint_ids'];
    if (completed is! List ||
        completed.any((id) => !ids.contains(id)) ||
        completed.toSet().length != completed.length) {
      throw const FormatException('Прогресс в снимке повреждён.');
    }
    final next = progress['next_checkpoint_id'];
    final expected = ids.where((id) => !completed.contains(id)).firstOrNull;
    if (!progress.containsKey('next_checkpoint_id') || next != expected) {
      throw const FormatException('Некорректная следующая точка маршрута.');
    }
    return RouteSnapshot._(payload, received.toUtc(), cached);
  }

  final Json payload;
  final DateTime receivedAt;
  final bool isCached;
  Json get route => jsonObject(payload['route']);
  Json get progress => jsonObject(payload['progress']);
  List<Json> get checkpoints =>
      (route['checkpoints']! as List).map(jsonObject).toList();
  String? get nextId => progress['next_checkpoint_id'] as String?;
}

class SnapshotRepository {
  SnapshotRepository(
    this.routes,
    this.database, {
    required this.session,
    required this.revision,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final HttpQuestRoutes routes;
  final QuestDatabase database;
  final ConfirmedSession? Function() session;
  final int Function() revision;
  final DateTime Function() _clock;
  final Map<String, int> _requests = {};
  Future<void> _writes = Future<void>.value();

  Future<T> _queue<T>(Future<T> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> clearUser(String user) =>
      _queue(() => database.deleteUserSnapshots(user));

  Future<RouteSnapshot> load(String id) async {
    final current = session();
    if (current == null) {
      throw const QuestApiError('Нет подтверждённой сессии.', status: 401);
    }
    final epoch = revision();
    final index = _requests.update(id, (value) => value + 1, ifAbsent: () => 1);
    void verify() {
      if (revision() != epoch ||
          session() != current ||
          _requests[id] != index) {
        throw const StaleSnapshot();
      }
    }

    try {
      final payload = await routes.snapshot(id);
      verify();
      final snapshot = RouteSnapshot.parse(payload, id, _clock());
      await _queue(() async {
        verify();
        await database.saveSnapshot(
          current.userId,
          id,
          jsonEncode(payload),
          snapshot.receivedAt,
        );
      });
      verify();
      return snapshot;
    } on QuestApiError catch (error) {
      verify();
      if (error.status == 404) {
        await _queue(() async {
          verify();
          await database.deleteSnapshot(current.userId, id);
        });
      }
      if (!error.temporary) rethrow;
      final row = await database.getSnapshot(current.userId, id);
      verify();
      if (row == null) {
        throw const QuestApiError(
          'Сохранённых данных для маршрута пока нет.',
          temporary: true,
        );
      }
      return RouteSnapshot.parse(
        jsonObject(jsonDecode(jsonString(row, 'snapshot_json'))),
        id,
        DateTime.parse(jsonString(row, 'received_at_utc')),
        cached: true,
      );
    }
  }

  Future<RouteSnapshot> mark(RouteSnapshot snapshot) async {
    final before = session();
    final epoch = revision();
    final next = snapshot.nextId;
    if (snapshot.isCached || next == null || before == null) {
      throw const QuestApiError('Отметка контрольной точки недоступна.');
    }
    final id = jsonString(snapshot.route, 'id');
    try {
      await routes.mark(id, next);
    } on QuestApiError catch (error) {
      if (error.status != 409) rethrow;
    }
    if (session() != before || revision() != epoch) throw const StaleSnapshot();
    return load(id);
  }
}
