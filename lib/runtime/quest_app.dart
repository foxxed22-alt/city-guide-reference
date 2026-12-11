import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../data/quest_api.dart';
import '../optional/asset_route_geojson_loader.dart';
import '../optional/route_map.dart';
import '../session/quest_session.dart';
import '../src/app/city_quest_app.dart';
import '../src/catalog/catalog_view_model.dart';
import '../src/ui/catalog_screen.dart';
import '../src/ui/not_found_screen.dart';
import '../src/ui/route_details_screen.dart';
import '../src/ui/route_form_screen.dart';
import '../src/ui/settings_screen.dart';
import '../ui/quest_private_screens.dart';
import 'catalog_preferences.dart';
import 'catalog_sources.dart';
import 'quest_runtime.dart';

class QuestApp extends StatefulWidget {
  const QuestApp({super.key, required this.runtime, this.onConfigureServer});
  final QuestRuntime runtime;
  final VoidCallback? onConfigureServer;

  @override
  State<QuestApp> createState() => _QuestAppState();
}

class _QuestAppState extends State<QuestApp> {
  late final GoRouter _router;
  late CatalogViewModel _model;
  final _themeMode = ValueNotifier(ThemeMode.system);
  int? _activeRevision;

  @override
  void initState() {
    super.initState();
    _model = CatalogViewModel(widget.runtime.routes);
    final session = widget.runtime.session;
    if (session == null) {
      unawaited(_model.load());
    } else {
      session.addListener(_sessionChanged);
      unawaited(session.restore());
    }
    _router = _buildRouter(session);
  }

  void _sessionChanged() {
    final session = widget.runtime.session!;
    final next = session.active == null ? null : session.revision;
    if (!mounted || next == _activeRevision) return;
    _activeRevision = next;
    final repo = widget.runtime.routes;
    if (repo is HttpCatalogRepository) repo.clearKnownRoutes();
    final previous = _model;
    setState(() {
      _model = CatalogViewModel(repo);
      if (next != null) unawaited(_model.load());
    });
    previous.dispose();
  }

  GoRouter _buildRouter(QuestSession? session) => GoRouter(
    refreshListenable: session,
    redirect: (context, state) {
      if (session == null) return null;
      final path = state.uri.path;
      if (session.active != null) {
        return path == '/login' || path == '/session-check' ? '/' : null;
      }
      final target = session.status == SessionStatus.guest
          ? '/login'
          : '/session-check';
      return path == target ? null : target;
    },
    routes: [
      if (session != null) ...[
        GoRoute(
          path: '/login',
          builder: (_, _) => QuestLoginScreen(
            session: session,
            onConfigureServer: widget.onConfigureServer,
          ),
        ),
        GoRoute(
          path: '/session-check',
          builder: (_, _) => QuestSessionCheckScreen(
            session: session,
            onConfigureServer: widget.onConfigureServer,
          ),
        ),
      ],
      GoRoute(
        path: '/',
        name: 'catalog',
        builder: (_, _) => const CatalogScreen(),
        routes: [
          GoRoute(
            path: 'settings',
            name: 'settings',
            builder: (_, _) => const SettingsScreen(),
          ),
          GoRoute(
            path: 'routes/new',
            name: 'route-create',
            builder: (_, _) => const RouteFormScreen.create(),
          ),
          GoRoute(
            path: 'routes/:routeId',
            name: 'route-details',
            builder: (_, state) {
              final id = state.pathParameters['routeId']!;
              final snapshots = widget.runtime.snapshots;
              return snapshots == null || session == null
                  ? RouteDetailsScreen(
                      key: ValueKey(id),
                      routeId: id,
                      showMap: true,
                    )
                  : QuestPrivateRouteScreen(
                      key: ValueKey(id),
                      id: id,
                      session: session,
                      snapshots: snapshots,
                      extraContent: (context, snapshot) => [
                        OutlinedButton.icon(
                          onPressed: () => context.pushNamed<void>(
                            'route-map',
                            pathParameters: {'routeId': id},
                            extra: jsonString(snapshot.route, 'title'),
                          ),
                          icon: const Icon(Icons.map_outlined),
                          label: const Text('Карта маршрута'),
                        ),
                      ],
                      editRoute: (context) async {
                        await context.pushNamed<void>(
                          'route-edit',
                          pathParameters: {'routeId': id},
                        );
                      },
                      actions: (context, snapshot) => [
                        IconButton(
                          tooltip: 'Удалить',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: snapshot.isCached
                              ? null
                              : () => _delete(context, id),
                        ),
                      ],
                    );
            },
            routes: [
              GoRoute(
                path: 'map',
                name: 'route-map',
                builder: (_, state) {
                  final id = state.pathParameters['routeId']!;
                  final title = state.extra as String? ?? 'Карта маршрута';
                  return Scaffold(
                    appBar: AppBar(title: Text(title)),
                    body: ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        RouteMapView(
                          routeId: id,
                          title: title,
                          loadGeoJson: _loadMap,
                        ),
                      ],
                    ),
                  );
                },
              ),
              GoRoute(
                path: 'edit',
                name: 'route-edit',
                builder: (_, state) => RouteFormScreen.edit(
                  routeId: state.pathParameters['routeId']!,
                ),
              ),
            ],
          ),
        ],
      ),
    ],
    errorBuilder: (_, state) => NotFoundScreen(path: state.uri.toString()),
  );

  Future<String?> _loadMap(String id) async {
    final network = widget.runtime.network;
    const asset = AssetRouteGeoJsonLoader();
    if (network == null) return asset(id);
    try {
      return jsonEncode(await network.map(id));
    } on QuestApiError catch (error) {
      if (error.status == 404) return null;
      if (error.temporary && widget.runtime.session == null) {
        final local = await asset(id);
        if (local != null) return local;
      }
      rethrow;
    }
  }

  Future<void> _delete(BuildContext context, String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить маршрут?'),
        content: const Text('Маршрут будет удалён из каталога.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted || _model.isSaving) return;
    if (await _model.deleteRoute(id)) {
      if (context.mounted) context.go('/');
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_model.errorMessage ?? 'Не удалось удалить маршрут.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    widget.runtime.session?.removeListener(_sessionChanged);
    _router.dispose();
    _themeMode.dispose();
    _model.dispose();
    widget.runtime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MultiProvider(
    providers: [
      ListenableProvider<ValueNotifier<ThemeMode>>.value(value: _themeMode),
      Provider<QuestRuntime>.value(value: widget.runtime),
      ChangeNotifierProvider<CatalogPreferences>.value(
        value: widget.runtime.preferences,
      ),
      ChangeNotifierProvider<CatalogViewModel>.value(value: _model),
    ],
    child: CityQuestApp(router: _router, themeMode: _themeMode),
  );
}
