import 'dart:io';

import 'package:city_quest/src/catalog/catalog_file.dart';
import 'package:city_quest/src/catalog/catalog_json.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('пустая страница возвращает пустой список', () {
    expect(decodeCatalog('{"items":[]}'), isEmpty);
  });

  test('валидная страница Q01 читается из fixture', () async {
    final routes = await loadCatalog(File('fixtures/catalog/page.json'));
    expect(routes, hasLength(3));
    expect(routes.first.id, 'market-secrets');
    expect(routes.first.district, 'Торговые ряды');
    expect(routes.first.difficulty, Difficulty.medium);
    expect(routes.first.estimatedMinutes, 25);
    expect(routes.last.estimatedMinutes, isNull);
  });

  test('пропущенная длительность загружается как null', () async {
    final routes = await loadCatalog(
      File('fixtures/catalog/missing-duration.json'),
    );
    expect(routes.single.id, 'market-secrets');
    expect(routes.single.estimatedMinutes, isNull);
  });

  test('длительность строкой отклоняется с путём поля', () async {
    final source = await File(
      'fixtures/catalog/invalid-duration-string.json',
    ).readAsString();
    expect(
      () => decodeCatalog(source),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('items[0].estimated_minutes'),
        ),
      ),
    );
  });

  test('неверный тип названия отклоняется с путём поля', () async {
    final source = await File(
      'fixtures/catalog/invalid-title.json',
    ).readAsString();
    expect(
      () => decodeCatalog(source),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('items[0].title'),
        ),
      ),
    );
  });

  test('повтор ID является ошибкой страницы', () {
    const source =
        '{"items":['
        '{"id":"same","title":"Один","district":"Центр","difficulty":"easy"},'
        '{"id":"same","title":"Два","district":"Центр","difficulty":"easy"}'
        ']}';
    expect(
      () => decodeCatalog(source),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('items[1].id'),
        ),
      ),
    );
  });

  test('кавычки в названии сохраняются', () async {
    final routes = await loadCatalog(
      File('fixtures/catalog/quoted-title.json'),
    );
    expect(routes.single.title, 'Музей „Вход с другой стороны“');
  });
}
