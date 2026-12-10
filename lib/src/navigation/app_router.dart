import 'package:go_router/go_router.dart';

import '../ui/catalog_screen.dart';
import '../ui/not_found_screen.dart';
import '../ui/route_details_screen.dart';
import '../ui/route_form_screen.dart';
import '../ui/settings_screen.dart';

GoRouter createRouter({String initialLocation = '/'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/',
        name: 'catalog',
        builder: (context, state) => const CatalogScreen(),
        routes: [
          GoRoute(
            path: 'settings',
            name: 'settings',
            builder: (context, state) => const SettingsScreen(),
          ),
          GoRoute(
            path: 'routes/new',
            name: 'route-create',
            builder: (context, state) => const RouteFormScreen.create(),
          ),
          GoRoute(
            path: 'routes/:routeId',
            name: 'route-details',
            builder: (context, state) => RouteDetailsScreen(
              routeId: state.pathParameters['routeId'] ?? '',
            ),
            routes: [
              GoRoute(
                path: 'edit',
                name: 'route-edit',
                builder: (context, state) => RouteFormScreen.edit(
                  routeId: state.pathParameters['routeId'] ?? '',
                ),
              ),
            ],
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) =>
        NotFoundScreen(path: state.uri.toString()),
  );
}
