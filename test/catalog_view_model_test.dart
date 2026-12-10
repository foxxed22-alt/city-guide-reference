import 'dart:async';
import 'dart:collection';

import 'package:city_quest/src/catalog/catalog_view_model.dart';
import 'package:city_quest/src/data/route_repository.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:city_quest/src/models/route_draft.dart';
import 'package:flutter_test/flutter_test.dart';

const route = QuestRoute(
  id: 'market-secrets',
  title: 'Секреты старого рынка',
  district: 'Торговые ряды',
  difficulty: Difficulty.medium,
  estimatedMinutes: 25,
);

const draft = RouteDraft(
  title: 'Голоса набережной',
  district: 'Речной квартал',
  difficulty: Difficulty.easy,
  estimatedMinutes: 35,
);

class FakeRouteRepository implements RouteRepository {
  final Queue<Future<List<QuestRoute>> Function()> listHandlers = Queue();
  Future<QuestRoute> Function(RouteDraft draft)? createHandler;
  int listCalls = 0;
  int createCalls = 0;

  @override
  Future<List<QuestRoute>> list() {
    listCalls++;
    final handler = listHandlers.isEmpty
        ? () async => const <QuestRoute>[]
        : listHandlers.removeFirst();
    return handler();
  }

  @override
  Future<QuestRoute> create(RouteDraft draft) {
    createCalls++;
    final handler = createHandler;
    if (handler == null) throw UnimplementedError('create не ожидался');
    return handler(draft);
  }

  @override
  Future<QuestRoute> update(String id, RouteDraft draft) =>
      throw UnimplementedError('update не ожидался');

  @override
  Future<void> delete(String id) =>
      throw UnimplementedError('delete не ожидался');
}

void main() {
  test(
    'load показывает loading, затем data после отложенного ответа',
    () async {
      final repository = FakeRouteRepository();
      final completer = Completer<List<QuestRoute>>();
      repository.listHandlers.add(() => completer.future);
      final viewModel = CatalogViewModel(repository);
      addTearDown(viewModel.dispose);

      final loading = viewModel.load();
      expect(viewModel.status, CatalogStatus.loading);
      completer.complete([route]);
      await loading;

      expect(viewModel.status, CatalogStatus.data);
      expect(viewModel.routes.single.id, 'market-secrets');
      expect(repository.listCalls, 1);
    },
  );

  test('успешный пустой ответ переводит каталог в empty', () async {
    final repository = FakeRouteRepository()
      ..listHandlers.add(() async => const []);
    final viewModel = CatalogViewModel(repository);
    addTearDown(viewModel.dispose);

    await viewModel.load();
    expect(viewModel.status, CatalogStatus.empty);
    expect(viewModel.routes, isEmpty);
  });

  test('ошибка даёт error, а повторный вызов возвращает data', () async {
    final repository = FakeRouteRepository()
      ..listHandlers.add(() async => throw StateError('Источник недоступен'))
      ..listHandlers.add(() async => [route]);
    final viewModel = CatalogViewModel(repository);
    addTearDown(viewModel.dispose);

    await viewModel.load();
    expect(viewModel.status, CatalogStatus.error);
    expect(viewModel.errorMessage, contains('Источник недоступен'));

    await viewModel.load();
    expect(viewModel.status, CatalogStatus.data);
    expect(viewModel.routes.single.id, 'market-secrets');
    expect(repository.listCalls, 2);
  });

  test(
    'повторное сохранение во время ожидания не дублирует операцию',
    () async {
      final repository = FakeRouteRepository();
      final completer = Completer<QuestRoute>();
      repository.createHandler = (_) => completer.future;
      final viewModel = CatalogViewModel(repository);
      addTearDown(viewModel.dispose);

      final first = viewModel.createRoute(draft);
      final second = await viewModel.createRoute(draft);
      expect(second, isFalse);
      expect(repository.createCalls, 1);

      const saved = QuestRoute(
        id: 'local-test',
        title: 'Голоса набережной',
        district: 'Речной квартал',
        difficulty: Difficulty.easy,
        estimatedMinutes: 35,
      );
      completer.complete(saved);
      expect(await first, isTrue);
      expect(viewModel.isSaving, isFalse);
      expect(viewModel.routes.single.id, 'local-test');
      expect(viewModel.status, CatalogStatus.data);
    },
  );
}
