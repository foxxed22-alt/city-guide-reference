import 'package:city_quest/src/catalog/route_queries.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:flutter_test/flutter_test.dart';

const marketA = QuestRoute(
  id: 'market-a',
  title: 'Секреты старого рынка',
  district: 'Торговые ряды',
  difficulty: Difficulty.medium,
  estimatedMinutes: 20,
);
const squareA = QuestRoute(
  id: 'square-a',
  title: 'Площадь утра',
  district: 'Старый центр',
  difficulty: Difficulty.easy,
  estimatedMinutes: 30,
);
const squareB = QuestRoute(
  id: 'square-b',
  title: 'Площадь вечера',
  district: 'Старый центр',
  difficulty: Difficulty.easy,
  estimatedMinutes: 30,
);
const longRoute = QuestRoute(
  id: 'long-route',
  title: 'Дальняя прогулка',
  district: 'Речной квартал',
  difficulty: Difficulty.hard,
  estimatedMinutes: 45,
);
const unknownTime = QuestRoute(
  id: 'unknown-time',
  title: 'Ночной променад',
  district: 'Речной квартал',
  difficulty: Difficulty.easy,
);

void main() {
  group('selectShortRoutes', () {
    test('включает границу 30 минут и исключает null', () {
      final routes = [longRoute, squareB, unknownTime, marketA, squareA];
      final selected = selectShortRoutes(routes, maxMinutes: 30);
      expect(selected.map((route) => route.id), [
        'market-a',
        'square-a',
        'square-b',
      ]);
      expect(
        selectShortRoutes(routes, maxMinutes: 29).map((route) => route.id),
        ['market-a'],
      );
      expect(routes.map((route) => route.id), [
        'long-route',
        'square-b',
        'unknown-time',
        'market-a',
        'square-a',
      ]);
    });

    test(
      'равная длительность сравнивается по ID независимо от входного порядка',
      () {
        final first = selectShortRoutes([squareA, squareB], maxMinutes: 30);
        final second = selectShortRoutes([squareB, squareA], maxMinutes: 30);
        expect(first.map((route) => route.id), ['square-a', 'square-b']);
        expect(second.map((route) => route.id), first.map((route) => route.id));
      },
    );

    test('Q01 дополнительно ограничивает подборку районом', () {
      final routes = [marketA, squareA, squareB];
      final selected = selectShortRoutes(
        routes,
        maxMinutes: 30,
        district: 'Торговые ряды',
      );
      expect(selected.map((route) => route.id), ['market-a']);
    });
  });

  group('filterCatalog', () {
    const routes = [
      QuestRoute(
        id: 'market-secrets',
        title: 'Секреты старого рынка',
        district: 'Торговые ряды',
        difficulty: Difficulty.medium,
        estimatedMinutes: 25,
      ),
      QuestRoute(
        id: 'courtyard-signs',
        title: 'Знаки тихих дворов',
        district: 'Почтовый квартал',
        difficulty: Difficulty.hard,
        estimatedMinutes: 30,
      ),
      unknownTime,
    ];

    test('Q01 ищет подстроку по названию и району без учёта регистра', () {
      expect(
        filterCatalog(
          routes,
          query: ' ТОРГОВЫЕ ',
          difficulty: Difficulty.medium,
        ).map((route) => route.id),
        ['market-secrets'],
      );
      expect(
        filterCatalog(
          routes,
          query: 'тихих',
          difficulty: Difficulty.hard,
        ).map((route) => route.id),
        ['courtyard-signs'],
      );
    });

    test('сложность применяется совместно с поиском', () {
      expect(
        filterCatalog(routes, query: ' ТОРГОВЫЕ ', difficulty: Difficulty.easy),
        isEmpty,
      );
    });

    test('пустой запрос после пробелов сохраняет исходный порядок', () {
      expect(filterCatalog(routes, query: '   ').map((route) => route.id), [
        'market-secrets',
        'courtyard-signs',
        'unknown-time',
      ]);
    });
  });
}
