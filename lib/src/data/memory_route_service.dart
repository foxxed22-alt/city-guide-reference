import 'dart:math';

import '../models/quest_route.dart';
import '../models/route_draft.dart';
import 'local_route_data_source.dart';

class MemoryRouteService implements LocalRouteDataSource {
  MemoryRouteService(Iterable<QuestRoute> initialRoutes, {Random? random})
    : _routes = <String, QuestRoute>{
        for (final route in initialRoutes) route.id: route,
      },
      _random = random ?? Random.secure();

  final Map<String, QuestRoute> _routes;
  final Random _random;

  @override
  Future<List<QuestRoute>> list() async => List.unmodifiable(_routes.values);

  @override
  Future<QuestRoute> create(RouteDraft draft) async {
    _validateDraft(draft);
    final route = QuestRoute(
      id: _newId(),
      title: draft.title.trim(),
      district: draft.district.trim(),
      difficulty: draft.difficulty,
      estimatedMinutes: draft.estimatedMinutes,
    );
    _routes[route.id] = route;
    return route;
  }

  @override
  Future<QuestRoute> update(String id, RouteDraft draft) async {
    if (!_routes.containsKey(id)) {
      throw StateError('Маршрут $id не найден');
    }
    _validateDraft(draft);
    final route = QuestRoute(
      id: id,
      title: draft.title.trim(),
      district: draft.district.trim(),
      difficulty: draft.difficulty,
      estimatedMinutes: draft.estimatedMinutes,
    );
    _routes[id] = route;
    return route;
  }

  @override
  Future<void> delete(String id) async {
    if (_routes.remove(id) == null) {
      throw StateError('Маршрут $id не найден');
    }
  }

  String _newId() {
    String id;
    do {
      final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
      final hex = bytes
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      id = 'local-$hex';
    } while (_routes.containsKey(id));
    return id;
  }

  void _validateDraft(RouteDraft draft) {
    final titleLength = draft.title.trim().runes.length;
    if (titleLength < 1 || titleLength > 120) {
      throw ArgumentError.value(
        draft.title,
        'title',
        'Название должно содержать от 1 до 120 символов',
      );
    }
    final districtLength = draft.district.trim().runes.length;
    if (districtLength < 1 || districtLength > 80) {
      throw ArgumentError.value(
        draft.district,
        'district',
        'Район должен содержать от 1 до 80 символов',
      );
    }
    final minutes = draft.estimatedMinutes;
    if (minutes != null && minutes < 1) {
      throw ArgumentError.value(
        minutes,
        'estimatedMinutes',
        'Длительность должна быть больше 0',
      );
    }
  }
}
