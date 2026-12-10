import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:city_quest/data/quest_api.dart';
import 'package:city_quest/data/quest_database.dart';
import 'package:city_quest/data/quest_snapshots.dart';
import 'package:city_quest/runtime/catalog_sources.dart';
import 'package:city_quest/session/quest_session.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:city_quest/src/models/route_draft.dart';

const _seed = {
  'id': 'market-secrets',
  'title': 'Секреты старого рынка',
  'district': 'Торговые ряды',
  'difficulty': 'medium',
  'estimated_minutes': 25,
};

const _point = {
  'id': 'market-gate',
  'route_id': 'market-secrets',
  'position': 1,
  'title': 'Рыночные ворота',
  'hint': 'Найдите старую вывеску.',
};

Json _payload({bool completed = false}) => {
  'route': {
    ..._seed,
    'checkpoints': [_point],
  },
  'progress': {
    'route_id': 'market-secrets',
    'completed_checkpoint_ids': [if (completed) 'market-gate'],
    'next_checkpoint_id': completed ? null : 'market-gate',
  },
};

http.Response _reply(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class _Storage implements SessionStorage {
  _Storage(this.token);
  String? token;
  Completer<String?>? pending;

  @override
  Future<String?> read() async =>
      pending == null ? token : await pending!.future;
  @override
  Future<void> write(String token) async => this.token = token;
  @override
  Future<void> clear() async => token = null;
}

void main() {
  setUpAll(sqfliteFfiInit);

  test('Потерянный ответ POST не вызывает автоматическую отправку', () async {
    var sends = 0;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      sends++;
      throw http.ClientException('Потерян ответ', request.url);
    });
    addTearDown(client.close);
    final repository = HttpCatalogRepository(
      HttpQuestRoutes(QuestApi(Uri.parse('https://quest.example'), client)),
    );
    const draft = RouteDraft(
      title: 'Голоса набережной',
      district: 'Речной квартал',
      difficulty: Difficulty.easy,
    );
    await expectLater(
      repository.create(draft),
      throwsA(
        isA<QuestApiError>().having(
          (error) => error.message,
          'message',
          contains('обновите каталог'),
        ),
      ),
    );
    expect(sends, 1);
  });

  test(
    'SQLite v1 → v2 → v3 сохраняет ID и null, проверяет позиции и каскад',
    () async {
      final folder = await Directory.systemTemp.createTemp('quest_migration_');
      addTearDown(() => folder.delete(recursive: true));
      final file = path.join(folder.path, 'city_quest.db');
      const record = {
        'id': 'migration',
        'title': 'Проверка миграции',
        'district': 'Речной квартал',
        'difficulty': 'easy',
        'estimated_minutes': null,
      };
      final old = QuestDatabase(
        databaseFactoryFfi,
        file,
        version: 1,
        seed: [_seed],
      );
      await old.create(record);
      await old.delete('market-secrets');
      expect(
        (await (await old.db).rawQuery(
          'PRAGMA user_version',
        )).single.values.single,
        1,
      );
      await old.close();

      final current = QuestDatabase(
        databaseFactoryFfi,
        file,
        version: 2,
        seed: [_seed],
      );
      expect((await current.get('migration'))!['estimated_minutes'], isNull);
      expect(await current.get('market-secrets'), isNull);
      expect(
        (await (await current.db).rawQuery(
          'PRAGMA user_version',
        )).single.values.single,
        2,
      );
      final point = {..._point, 'route_id': 'migration'};
      await current.addCheckpoint(point);
      await current.addCheckpoint({...point, 'id': 'other', 'position': 2});
      await expectLater(
        current.addCheckpoint({...point, 'id': 'duplicate'}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        current.addCheckpoint({...point, 'id': 'orphan', 'route_id': 'gone'}),
        throwsA(isA<DatabaseException>()),
      );
      expect(
        (await current.checkpoints('migration')).map((row) => row['position']),
        [1, 2],
      );
      await current.close();

      final upgraded = QuestDatabase(databaseFactoryFfi, file);
      expect(
        (await (await upgraded.db).rawQuery(
          'PRAGMA user_version',
        )).single.values.single,
        3,
      );
      expect((await upgraded.get('migration'))!['district'], 'Речной квартал');
      await upgraded.delete('migration');
      expect(await upgraded.checkpoints('migration'), isEmpty);
      await upgraded.close();
    },
  );

  test('HTTP Q01 отправляет районный поиск и актуальное смещение', () async {
    final client = MockClient((req) async {
      expect(req.url.path, '/api/v1/routes');
      expect(req.url.queryParameters, {
        'q': 'торговые',
        'limit': '2',
        'offset': '0',
        'search_in': 'title_or_district',
        'difficulty': 'medium',
      });
      return _reply({
        'items': [_seed],
        'next_offset': null,
      });
    });
    final repo = HttpQuestRoutes(
      QuestApi(Uri.parse('http://localhost:8000'), client),
    );
    final page = await repo.page('торговые', 'medium', 0, 2);
    expect(page['next_offset'], isNull);
    expect(page['items'], [_seed]);
  });

  test('422 возвращает ошибки полей и не дублирует POST', () async {
    var requests = 0;
    final client = MockClient((req) async {
      requests++;
      expect(req.method, 'POST');
      expect(
        jsonObject(jsonDecode(utf8.decode(req.bodyBytes)))['district'],
        'Новый район',
      );
      return _reply({
        'detail': [
          {
            'loc': ['body', 'estimated_minutes'],
            'msg': 'Слишком мало минут.',
          },
        ],
      }, 422);
    });
    final routes = HttpQuestRoutes(
      QuestApi(Uri.parse('http://localhost:8000'), client),
    );
    await expectLater(
      routes.create({..._seed, 'district': 'Новый район'}),
      throwsA(
        isA<QuestApiError>().having(
          (e) => e.fields['estimated_minutes'],
          'field',
          'Слишком мало минут.',
        ),
      ),
    );
    expect(requests, 1);
  });

  test('PATCH сохраняет явный null, DELETE принимает пустой 204', () async {
    final client = MockClient((request) async {
      if (request.method == 'PATCH') {
        expect(jsonDecode(request.body), {'estimated_minutes': null});
        return _reply({..._seed, 'estimated_minutes': null});
      }
      expect(request.method, 'DELETE');
      return http.Response('', 204);
    });
    final repo = HttpQuestRoutes(
      QuestApi(Uri.parse('http://localhost:8000'), client),
    );
    expect(
      (await repo.update('market-secrets', {
        'estimated_minutes': null,
      }))['estimated_minutes'],
      isNull,
    );
    await repo.delete('market-secrets');
  });

  test(
    'Холодный старт ждёт secure storage и оставляет сессию закрытой при сбое',
    () async {
      final storage = _Storage('local-test-token')
        ..pending = Completer<String?>();
      var network = 0;
      final client = MockClient((req) async {
        network++;
        expect(req.headers['authorization'], 'Bearer local-test-token');
        return _reply({}, 503);
      });
      final session = QuestSession(
        QuestApi(Uri.parse('https://quest.example'), client),
        storage,
      );
      addTearDown(session.dispose);
      final restoring = session.restore();
      expect(session.status, SessionStatus.checking);
      expect(session.active, isNull);
      expect(network, 0);
      storage.pending!.complete(storage.token);
      await restoring;
      expect(session.status, SessionStatus.unavailable);
      expect(session.active, isNull);
      expect(storage.token, isNotNull);
    },
  );

  test(
    '200 → некорректный 200 → 503 сохраняет время, 404 удаляет снимок',
    () async {
      final store = QuestDatabase(databaseFactoryFfi, inMemoryDatabasePath);
      addTearDown(store.close);
      var session = ConfirmedSession(
        'walker-one',
        'test-one',
        DateTime.utc(2030),
      );
      var revision = 1;
      var status = 200;
      var malformed = false;
      var completed = false;
      var stamp = DateTime.utc(2026, 12, 8, 8, 15);
      final client = MockClient((req) async {
        return _reply(malformed ? {} : _payload(completed: completed), status);
      });
      final repo = SnapshotRepository(
        HttpQuestRoutes(QuestApi(Uri.parse('https://quest.example'), client)),
        store,
        session: () => session,
        revision: () => revision,
        clock: () => stamp,
      );

      final first = await repo.load('market-secrets');
      expect(first.nextId, 'market-gate');
      malformed = true;
      await expectLater(repo.load('market-secrets'), throwsFormatException);
      status = 503;
      final cached = await repo.load('market-secrets');
      expect(cached.isCached, isTrue);
      expect(cached.receivedAt, first.receivedAt);
      await expectLater(repo.mark(cached), throwsA(isA<QuestApiError>()));

      session = ConfirmedSession('walker-two', 'test-two', DateTime.utc(2030));
      revision++;
      await expectLater(
        repo.load('market-secrets'),
        throwsA(isA<QuestApiError>()),
      );
      session = ConfirmedSession('walker-one', 'test-one', DateTime.utc(2030));
      revision++;
      status = 200;
      malformed = false;
      completed = true;
      stamp = stamp.add(const Duration(minutes: 2));
      final fresh = await repo.load('market-secrets');
      expect(fresh.nextId, isNull);
      expect(fresh.receivedAt, stamp);
      status = 404;
      await expectLater(
        repo.load('market-secrets'),
        throwsA(isA<QuestApiError>()),
      );
      status = 503;
      await expectLater(
        repo.load('market-secrets'),
        throwsA(isA<QuestApiError>()),
      );
      expect(await store.getSnapshot('walker-one', 'market-secrets'), isNull);
    },
  );

  test(
    'Поздний ответ первой сессии не записывается после смены аккаунта',
    () async {
      final store = QuestDatabase(databaseFactoryFfi, inMemoryDatabasePath);
      addTearDown(store.close);
      final response = Completer<http.Response>();
      final client = MockClient((_) => response.future);
      var identity = ConfirmedSession(
        'walker-one',
        'test-one',
        DateTime.utc(2030),
      );
      var revision = 0;
      final repo = SnapshotRepository(
        HttpQuestRoutes(QuestApi(Uri.parse('https://quest.example'), client)),
        store,
        session: () => identity,
        revision: () => revision,
      );
      final oldRequest = repo.load('market-secrets');
      final assertion = expectLater(oldRequest, throwsA(isA<StaleSnapshot>()));
      identity = ConfirmedSession('walker-two', 'test-two', DateTime.utc(2030));
      revision++;
      response.complete(_reply(_payload()));
      await assertion;
      expect(await store.getSnapshot('walker-one', 'market-secrets'), isNull);
      expect(await store.getSnapshot('walker-two', 'market-secrets'), isNull);
    },
  );
}
