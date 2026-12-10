import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:city_quest/data/quest_api.dart';
import 'package:city_quest/runtime/catalog_sources.dart';
import 'package:city_quest/src/catalog/catalog_view_model.dart';

http.Response _page(String id, int? next) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'items': [
        {
          'id': id,
          'title': 'Маршрут $id',
          'district': 'Район',
          'difficulty': 'easy',
          'estimated_minutes': 40,
        },
      ],
      'next_offset': next,
    }),
  ),
  200,
);

void main() {
  test('Поздний ответ A не меняет результаты и смещение запроса B', () async {
    final a = Completer<http.Response>();
    final b = Completer<http.Response>();
    final attempts = <(String?, String?)>[];
    final client = MockClient((req) async {
      final query = req.url.queryParameters['q'];
      final offset = req.url.queryParameters['offset'];
      attempts.add((query, offset));
      if (offset == '2') return _page('tram-clock', null);
      return query == 'рынка' ? a.future : b.future;
    });
    addTearDown(client.close);
    final model = CatalogViewModel(
      HttpCatalogRepository(
        HttpQuestRoutes(QuestApi(Uri.parse('http://localhost:8000'), client)),
      ),
    );
    addTearDown(model.dispose);
    final first = model.changeSearch('рынка', null);
    final latest = model.changeSearch('трамвая', null);
    b.complete(_page('tram-trail', 2));
    await latest;
    a.complete(_page('market-secrets', null));
    await first;
    expect(model.routes.single.id, 'tram-trail');
    expect(model.hasMore, isTrue);
    expect(model.isLoading, isFalse);
    await model.loadNext();
    expect(attempts, [('рынка', '0'), ('трамвая', '0'), ('трамвая', '2')]);
    expect(model.routes.map((route) => route.id), ['tram-trail', 'tram-clock']);
    expect(model.hasMore, isFalse);
  });
}
