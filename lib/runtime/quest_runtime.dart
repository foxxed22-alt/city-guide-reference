import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import '../data/quest_api.dart';
import '../data/quest_database.dart';
import '../data/quest_snapshots.dart';
import '../session/quest_session.dart';
import '../src/catalog/catalog_asset.dart';
import '../src/data/local_route_repository.dart';
import '../src/data/memory_route_service.dart';
import '../src/data/route_repository.dart';
import 'catalog_preferences.dart';
import 'catalog_sources.dart';
import 'guide_http_client.dart';
import 'guide_server.dart';

class QuestRuntime {
  QuestRuntime._(
    this.routes,
    this.preferences, {
    this.database,
    this.network,
    this.session,
    this.snapshots,
    this.client,
  });

  final RouteRepository routes;
  final CatalogPreferences preferences;
  final QuestDatabase? database;
  final HttpQuestRoutes? network;
  final QuestSession? session;
  final SnapshotRepository? snapshots;
  final http.Client? client;

  static Future<QuestRuntime> open({Uri? serverAddress}) async {
    final endpoint = serverAddress?.origin ?? guideDefaultServer;
    final protected =
        serverAddress != null || const bool.fromEnvironment('QUEST_PROTECTED');
    const simulation = bool.fromEnvironment('QUEST_IN_MEMORY');
    const dbVersion = int.fromEnvironment('QUEST_DB_VERSION', defaultValue: 3);
    if (protected && Uri.tryParse(endpoint)?.scheme != 'https') {
      throw ArgumentError(
        'В QUEST_API_BASE укажите адрес защищённого HTTPS API.',
      );
    }
    if (protected && (kIsWeb || simulation || dbVersion < 3)) {
      throw ArgumentError('Защищённый режим требует Android и схему SQLite 3.');
    }
    final preferences = await CatalogPreferences.load();
    final initial = await loadBundledCatalog(rootBundle);
    final database = kIsWeb || simulation
        ? null
        : await QuestDatabase.inDataDirectory(
            databaseFactory,
            seed: initial.map(encodeRoute).toList(),
            version: dbVersion,
            databaseName: protected
                ? snapshotDatabaseName(Uri.parse(endpoint))
                : 'city_quest.db',
          );

    if (endpoint.isEmpty) {
      return QuestRuntime._(
        database == null
            ? LocalRouteRepository(MemoryRouteService(initial))
            : SqliteCatalogRepository(database),
        preferences,
        database: database,
      );
    }
    final address = Uri.parse(endpoint);
    final client = protected ? guideHttpClient(address) : http.Client();
    try {
      final api = QuestApi(address, client);
      SnapshotRepository? snapshots;
      final session = protected
          ? QuestSession(
              api,
              SecureSessionStorage(api.base.origin),
              clearSnapshots: (user) async => snapshots!.clearUser(user),
            )
          : null;
      final network = HttpQuestRoutes(
        api,
        getToken: session == null ? null : () => session.active?.token,
        onUnauthorized: session == null
            ? null
            : () => unawaited(session.invalidate()),
      );
      if (session != null) {
        snapshots = SnapshotRepository(
          network,
          database!,
          session: () => session.active,
          revision: () => session.revision,
        );
      }
      return QuestRuntime._(
        HttpCatalogRepository(network),
        preferences,
        database: database,
        network: network,
        session: session,
        snapshots: snapshots,
        client: client,
      );
    } catch (_) {
      client.close();
      preferences.dispose();
      await database?.close();
      rethrow;
    }
  }

  void dispose() {
    session?.dispose();
    preferences.dispose();
    client?.close();
    unawaited(database?.close());
  }
}
