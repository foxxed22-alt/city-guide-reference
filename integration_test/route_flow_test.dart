import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:city_quest/data/quest_api.dart';
import 'package:city_quest/data/quest_database.dart';
import 'package:city_quest/data/quest_snapshots.dart';
import 'package:city_quest/session/quest_session.dart';
import 'package:city_quest/ui/quest_private_screens.dart';

class _LocalToken implements SessionStorage {
  String? token;
  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String token) async => this.token = token;
  @override
  Future<void> clear() async => token = null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Вход, отметка tram-depot и офлайн-карточка', (tester) async {
    final database = QuestDatabase(databaseFactory, inMemoryDatabasePath);
    addTearDown(database.close);
    var online = true;
    var marks = 0;
    final client = MockClient((request) async {
      final Json payload;
      if (request.url.path == '/api/v1/session') {
        expect(request.method, 'POST');
        payload = {
          'user_id': 'walker-one',
          'access_token': 'fixture-token',
          'expires_in': 900,
        };
      } else {
        expect(request.headers['authorization'], 'Bearer fixture-token');
        if (request.method == 'PUT') {
          expect(
            request.url.path,
            '/api/v1/routes/tram-trail/progress/tram-depot',
          );
          marks++;
        }
        if (!online) return http.Response('{}', 503);
        payload = {
          'route': {
            'id': 'tram-trail',
            'title': 'По следам старого трамвая',
            'district': 'Старый центр',
            'difficulty': 'easy',
            'estimated_minutes': 40,
            'checkpoints': [
              {
                'id': 'tram-depot',
                'title': 'Трамвайное депо',
                'hint': 'Найдите ворота.',
              },
              {
                'id': 'tram-clock',
                'title': 'Трамвайные часы',
                'hint': 'Найдите часы.',
              },
            ],
          },
          'progress': {
            'route_id': 'tram-trail',
            'completed_checkpoint_ids': [if (marks > 0) 'tram-depot'],
            'next_checkpoint_id': marks == 0 ? 'tram-depot' : 'tram-clock',
          },
        };
      }
      return http.Response.bytes(utf8.encode(jsonEncode(payload)), 200);
    });
    addTearDown(client.close);
    final api = QuestApi(Uri.parse('https://quest.example'), client);
    final session = QuestSession(api, _LocalToken());
    addTearDown(session.dispose);
    final snapshots = SnapshotRepository(
      HttpQuestRoutes(api, getToken: () => session.active?.token),
      database,
      session: () => session.active,
      revision: () => session.revision,
    );
    await session.restore();
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: session,
          builder: (_, _) => session.active != null
              ? QuestPrivateRouteScreen(
                  id: 'tram-trail',
                  session: session,
                  snapshots: snapshots,
                )
              : QuestLoginScreen(session: session),
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'walker-one');
    await tester.enterText(find.byType(TextFormField).last, 'fixture-password');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.tap(find.text('Войти'));
    await tester.pumpAndSettle();
    expect(find.text('Прогресс: 0 из 2'), findsOneWidget);
    await tester.tap(find.text('Отметить следующую точку'));
    await tester.pumpAndSettle();
    expect(find.text('Трамвайные часы'), findsOneWidget);
    expect(find.text('Прогресс: 1 из 2'), findsOneWidget);

    online = false;
    await tester.tap(find.byTooltip('Обновить'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Сохранено'), findsOneWidget);
    expect(find.text('Найдите часы.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Отметить следующую точку'),
          )
          .onPressed,
      isNull,
    );
    expect(marks, 1);
  });
}
