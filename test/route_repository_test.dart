import 'package:city_quest/src/data/local_route_repository.dart';
import 'package:city_quest/src/data/memory_route_service.dart';
import 'package:city_quest/src/data/route_repository.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:city_quest/src/models/route_draft.dart';
import 'package:flutter_test/flutter_test.dart';

const seed = QuestRoute(
  id: 'market-secrets',
  title: 'Секреты старого рынка',
  district: 'Торговые ряды',
  difficulty: Difficulty.medium,
  estimatedMinutes: 25,
);

const voicesDraft = RouteDraft(
  title: 'Голоса набережной',
  district: 'Речной квартал',
  difficulty: Difficulty.easy,
  estimatedMinutes: 35,
);

void main() {
  test(
    'LocalRouteRepository выполняет create/update/delete по стабильному ID',
    () async {
      final RouteRepository repository = LocalRouteRepository(
        MemoryRouteService([seed]),
      );
      expect((await repository.list()).map((route) => route.id), [
        'market-secrets',
      ]);

      final created = await repository.create(voicesDraft);
      expect(created.id, startsWith('local-'));
      expect(created.id, hasLength('local-'.length + 32));
      expect((await repository.list()).map((route) => route.id), [
        'market-secrets',
        created.id,
      ]);

      final updated = await repository.update(
        created.id,
        const RouteDraft(
          title: 'Голоса набережной',
          district: 'Новый речной квартал',
          difficulty: Difficulty.medium,
        ),
      );
      expect(updated.id, created.id);
      expect(updated.district, 'Новый речной квартал');
      expect((await repository.list()), hasLength(2));

      await repository.delete(created.id);
      expect((await repository.list()).map((route) => route.id), [
        'market-secrets',
      ]);
      await expectLater(repository.delete(created.id), throwsStateError);
    },
  );

  test(
    'список защищён от изменения снаружи, а черновик нормализует пробелы',
    () async {
      final repository = LocalRouteRepository(MemoryRouteService([seed]));
      final routes = await repository.list();
      expect(() => routes.add(seed), throwsUnsupportedError);

      final created = await repository.create(
        const RouteDraft(
          title: '  Прогулка с краями  ',
          district: '  Торговые ряды  ',
          difficulty: Difficulty.easy,
        ),
      );
      expect(created.title, 'Прогулка с краями');
      expect(created.district, 'Торговые ряды');
    },
  );

  test('источник отклоняет невалидные значения и неизвестный ID', () async {
    final repository = LocalRouteRepository(MemoryRouteService(const []));
    await expectLater(
      repository.create(
        const RouteDraft(
          title: '',
          district: 'Центр',
          difficulty: Difficulty.easy,
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      repository.update('missing', voicesDraft),
      throwsStateError,
    );
  });
}
