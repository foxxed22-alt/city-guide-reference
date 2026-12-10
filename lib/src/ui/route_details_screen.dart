import 'package:flutter/material.dart';

import '../models/quest_route.dart';
import '../../optional/route_share.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../catalog/catalog_view_model.dart';
import 'not_found_screen.dart';
import 'route_details_body.dart';

class RouteDetailsScreen extends StatefulWidget {
  const RouteDetailsScreen({
    super.key,
    required this.routeId,
    this.showMap = false,
  });

  final String routeId;
  final bool showMap;

  @override
  State<RouteDetailsScreen> createState() => _RouteDetailsScreenState();
}

class _RouteDetailsScreenState extends State<RouteDetailsScreen> {
  Future<QuestRoute?>? _loading;
  String get routeId => widget.routeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewModel = context.read<CatalogViewModel>();
    if (viewModel.usesServerSearch) {
      _loading ??= Future.microtask(() => viewModel.fetchRoute(routeId));
    }
  }

  @override
  void didUpdateWidget(RouteDetailsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeId != routeId && _loading != null) {
      final model = context.read<CatalogViewModel>();
      _loading = Future.microtask(() => model.fetchRoute(routeId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<CatalogViewModel>();

    if (_loading != null) {
      return FutureBuilder<QuestRoute?>(
        future: _loading,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Scaffold(
              appBar: AppBar(title: const Text('Маршрут')),
              body: const Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.hasError) {
            return Scaffold(
              appBar: AppBar(title: const Text('Маршрут')),
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(snapshot.error.toString()),
                    FilledButton(
                      onPressed: () => setState(() {
                        _loading = Future.microtask(
                          () => viewModel.fetchRoute(routeId),
                        );
                      }),
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ),
            );
          }
          if (snapshot.data == null) return NotFoundScreen(routeId: routeId);
          return _buildDetails(
            context,
            viewModel,
            viewModel.routeById(routeId) ?? snapshot.data!,
          );
        },
      );
    }

    if (viewModel.status == CatalogStatus.initial ||
        viewModel.status == CatalogStatus.loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Маршрут')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (viewModel.status == CatalogStatus.error) {
      return Scaffold(
        appBar: AppBar(title: const Text('Маршрут')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(viewModel.errorMessage ?? 'Не удалось загрузить маршрут'),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: viewModel.load,
                  child: const Text('Повторить'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final route = viewModel.routeById(routeId);
    if (route == null) return NotFoundScreen(routeId: routeId);
    return _buildDetails(context, viewModel, route);
  }

  Widget _buildDetails(
    BuildContext context,
    CatalogViewModel viewModel,
    QuestRoute route,
  ) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Карточка маршрута'),
        actions: [
          IconButton(
            tooltip: 'Редактировать',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.pushNamed(
              'route-edit',
              pathParameters: {'routeId': route.id},
            ),
          ),
          IconButton(
            tooltip: 'Удалить',
            icon: const Icon(Icons.delete_outline),
            onPressed: viewModel.isSaving
                ? null
                : () => _confirmDelete(context, route.id),
          ),
        ],
      ),
      body: SafeArea(
        child: RouteDetailsBody(
          route: route,
          actions: [
            RouteShareButton(
              routeId: route.id,
              title: route.title,
              district: route.district,
            ),
            if (widget.showMap)
              OutlinedButton.icon(
                onPressed: () => context.pushNamed<void>(
                  'route-map',
                  pathParameters: {'routeId': route.id},
                  extra: route.title,
                ),
                icon: const Icon(Icons.map_outlined),
                label: const Text('Карта маршрута'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить маршрут?'),
        content: const Text('Запись будет удалена из каталога.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final viewModel = context.read<CatalogViewModel>();
    final success = await viewModel.deleteRoute(id);
    if (!context.mounted) return;
    if (success) {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/');
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(viewModel.errorMessage ?? 'Не удалось удалить маршрут'),
        ),
      );
    }
  }
}
