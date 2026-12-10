import 'dart:async';

import 'package:city_quest/data/quest_api.dart';
import 'package:city_quest/src/catalog/catalog_view_model.dart';
import 'package:city_quest/src/data/route_repository.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:city_quest/src/models/route_draft.dart';
import 'package:city_quest/src/ui/route_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Forms implements RouteRepository {
  final answer = Completer<QuestRoute>();
  final drafts = <RouteDraft>[];

  @override
  Future<QuestRoute> create(RouteDraft draft) async {
    drafts.add(draft);
    if (drafts.length == 1) return answer.future;
    return QuestRoute(
      id: 'confirmed',
      title: draft.title,
      district: draft.district,
      difficulty: draft.difficulty,
      estimatedMinutes: draft.estimatedMinutes,
    );
  }

  @override
  Future<List<QuestRoute>> list() async => [];
  @override
  Future<QuestRoute> update(String id, RouteDraft draft) =>
      throw UnimplementedError();
  @override
  Future<void> delete(String id) => throw UnimplementedError();
}

void main() {
  testWidgets(
    '422 выделяет поля, не стирает район и блокирует повторную отправку',
    (tester) async {
      final repository = _Forms();
      final model = CatalogViewModel(repository);
      addTearDown(model.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: model,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const RouteFormScreen.create(),
                    ),
                  ),
                  child: const Text('Открыть форму'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Открыть форму'));
      await tester.pumpAndSettle();
      final title = find.byKey(const ValueKey('route-title'));
      final district = find.byKey(const ValueKey('route-district'));
      final minutes = find.byKey(const ValueKey('route-estimated_minutes'));
      await tester.enterText(title, 'Исходный заголовок');
      await tester.enterText(district, 'Новый район');
      await tester.enterText(minutes, '25');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      final save = find.byKey(const ValueKey('route-save'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(repository.drafts, hasLength(1));

      repository.answer.completeError(
        const QuestApiError(
          'Данные отклонены.',
          status: 422,
          fields: {
            'title': 'Заголовок занят.',
            'estimated_minutes': 'Уточните время.',
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Заголовок занят.'), findsOneWidget);
      expect(find.text('Уточните время.'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(district).controller!.text,
        'Новый район',
      );
      await tester.enterText(title, 'Исправленный заголовок');
      await tester.pump();
      expect(find.text('Заголовок занят.'), findsNothing);
      expect(find.text('Уточните время.'), findsOneWidget);
      await tester.enterText(minutes, '31');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.drafts, hasLength(2));
      expect(repository.drafts.last.district, 'Новый район');
      expect(repository.drafts.last.title, 'Исправленный заголовок');
      expect(model.routeById('confirmed')?.estimatedMinutes, 31);
    },
  );
}
