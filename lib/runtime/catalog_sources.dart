import 'dart:convert';
import 'dart:math';

import '../data/quest_api.dart';
import '../data/quest_database.dart';
import '../src/catalog/catalog_json.dart';
import '../src/catalog/route_queries.dart';
import '../src/data/route_repository.dart';
import '../src/models/quest_route.dart';
import '../src/models/route_draft.dart';

class CatalogPage {
  const CatalogPage(this.items, this.nextOffset);
  final List<QuestRoute> items;
  final int? nextOffset;
}

abstract interface class PagedRouteRepository implements RouteRepository {
  Future<CatalogPage> page({
    String query = '',
    Difficulty? difficulty,
    int offset = 0,
    int limit = 2,
  });
  Future<QuestRoute?> getById(String id);
}

Json encodeRoute(QuestRoute route) => {
  'id': route.id,
  'title': route.title,
  'district': route.district,
  'difficulty': route.difficulty.name,
  'estimated_minutes': route.estimatedMinutes,
};

Json _draftFields(RouteDraft draft) => {
  'title': draft.title.trim(),
  'district': draft.district.trim(),
  'difficulty': draft.difficulty.name,
  'estimated_minutes': draft.estimatedMinutes,
};

QuestRoute _decodeRoute(Json data) => _decodeRoutes([data]).single;

List<QuestRoute> _decodeRoutes(List<Object?> items) =>
    decodeCatalog(jsonEncode({'items': items}));

class SqliteCatalogRepository implements PagedRouteRepository {
  SqliteCatalogRepository(this.database);
  final QuestDatabase database;
  final Random _random = Random.secure();

  @override
  Future<List<QuestRoute>> list() async => _decodeRoutes(await database.list());

  @override
  Future<QuestRoute?> getById(String id) async {
    final row = await database.get(id);
    return row == null ? null : _decodeRoute(row);
  }

  @override
  Future<CatalogPage> page({
    String query = '',
    Difficulty? difficulty,
    int offset = 0,
    int limit = 2,
  }) async {
    final filtered = filterCatalog(
      await list(),
      query: query,
      difficulty: difficulty,
    );
    return slicePage(filtered, offset: offset, limit: limit);
  }

  @override
  Future<QuestRoute> create(RouteDraft draft) async {
    final entropy = List.generate(
      16,
      (_) => _random.nextInt(256),
    ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    final data = {'id': 'local-$entropy', ..._draftFields(draft)};
    await database.create(data);
    return _decodeRoute(data);
  }

  @override
  Future<QuestRoute> update(String id, RouteDraft draft) async {
    final data = {'id': id, ..._draftFields(draft)};
    await database.update(data);
    return _decodeRoute(data);
  }

  @override
  Future<void> delete(String id) => database.delete(id);
}

CatalogPage slicePage(
  List<QuestRoute> filtered, {
  required int offset,
  required int limit,
}) {
  if (offset >= filtered.length) return const CatalogPage([], null);
  final end = min(offset + limit, filtered.length);
  return CatalogPage(
    filtered.sublist(offset, end),
    end == filtered.length ? null : end,
  );
}

class HttpCatalogRepository implements PagedRouteRepository {
  HttpCatalogRepository(this.http);
  final HttpQuestRoutes http;
  final Map<String, QuestRoute> _known = {};

  void clearKnownRoutes() => _known.clear();

  @override
  Future<List<QuestRoute>> list() async => (await page(limit: 100)).items;

  @override
  Future<CatalogPage> page({
    String query = '',
    Difficulty? difficulty,
    int offset = 0,
    int limit = 2,
  }) async {
    final body = await http.page(query, difficulty?.name, offset, limit);
    final items = _decodeRoutes(body['items']! as List);
    return CatalogPage(items, body['next_offset'] as int?);
  }

  @override
  Future<QuestRoute?> getById(String id) async {
    try {
      final item = _decodeRoute(await http.get(id));
      if (item.id != id) {
        throw const FormatException('Сервер вернул карточку другого маршрута.');
      }
      _known[id] = item;
      return item;
    } on QuestApiError catch (error) {
      if (error.status == 404) return null;
      rethrow;
    }
  }

  @override
  Future<QuestRoute> create(RouteDraft draft) async {
    try {
      return _decodeRoute(await http.create(_draftFields(draft)));
    } on QuestApiError catch (error) {
      if (!error.temporary) rethrow;
      throw QuestApiError(
        'Ответ о создании потерян. Перед повтором обновите каталог '
        'и проверьте, появился ли маршрут с таким названием.',
        status: error.status,
        temporary: true,
      );
    }
  }

  @override
  Future<QuestRoute> update(String id, RouteDraft draft) async {
    final original = _known[id] ?? await getById(id);
    if (original == null) {
      throw const QuestApiError('Маршрут не найден.', status: 404);
    }
    final existing = encodeRoute(original);
    final changes = _draftFields(draft)
      ..removeWhere((key, value) => existing[key] == value);
    if (changes.isEmpty) return original;
    final result = _decodeRoute(await http.update(id, changes));
    if (result.id != id) throw const FormatException('ID маршрута изменился.');
    _known[id] = result;
    return result;
  }

  @override
  Future<void> delete(String id) async {
    await http.delete(id);
    _known.remove(id);
  }
}
