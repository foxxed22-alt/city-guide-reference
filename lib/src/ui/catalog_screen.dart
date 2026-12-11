import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../runtime/catalog_preferences.dart';
import '../catalog/catalog_view_model.dart';
import '../catalog/route_queries.dart';
import '../models/quest_route.dart';
import 'route_card.dart';
import 'route_labels.dart';

class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  Difficulty? _difficulty;
  Timer? _searchDelay;

  @override
  void dispose() {
    _searchDelay?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<CatalogViewModel>();
    final brightness = Theme.of(context).brightness;
    final themeMode = context.read<ValueNotifier<ThemeMode>>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Маршруты'),
        actions: [
          IconButton(
            tooltip: brightness == Brightness.dark
                ? 'Переключить на светлую тему'
                : 'Переключить на тёмную тему',
            icon: Icon(
              brightness == Brightness.dark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
            ),
            onPressed: () {
              themeMode.value = brightness == Brightness.dark
                  ? ThemeMode.light
                  : ThemeMode.dark;
            },
          ),
          IconButton(
            tooltip: 'Настройки',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.pushNamed('settings'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.pushNamed('route-create'),
        icon: const Icon(Icons.add),
        label: const Text('Добавить маршрут'),
      ),
      body: SafeArea(top: false, child: _buildBody(viewModel)),
    );
  }

  Widget _buildBody(CatalogViewModel viewModel) {
    if (viewModel.usesServerSearch) return _buildCatalog(viewModel);
    switch (viewModel.status) {
      case CatalogStatus.initial:
      case CatalogStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case CatalogStatus.error:
        return _MessagePane(
          icon: Icons.cloud_off_outlined,
          title: 'Не удалось загрузить каталог',
          message: viewModel.errorMessage ?? 'Проверьте источник данных.',
          action: FilledButton(
            onPressed: () => context.read<CatalogViewModel>().load(),
            child: const Text('Повторить'),
          ),
        );
      case CatalogStatus.empty:
        return _MessagePane(
          icon: Icons.map_outlined,
          title: 'Маршрутов пока нет',
          message: 'Добавьте первую прогулку в локальный каталог.',
          action: FilledButton.icon(
            onPressed: () => context.pushNamed('route-create'),
            icon: const Icon(Icons.add),
            label: const Text('Добавить маршрут'),
          ),
        );
      case CatalogStatus.data:
        return _buildCatalog(viewModel);
    }
  }

  Widget _buildCatalog(CatalogViewModel viewModel) {
    final sort = context.watch<CatalogPreferences?>()?.sortByTitle ?? false;
    final visibleRoutes = [
      ...viewModel.usesServerSearch
          ? viewModel.routes
          : filterCatalog(
              viewModel.routes,
              query: _query,
              difficulty: _difficulty,
            ),
    ];
    if (sort) {
      visibleRoutes.sort((a, b) {
        final title = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return title == 0 ? a.id.compareTo(b.id) : title;
      });
    }

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final header = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Поиск по названию или району',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              setState(() => _query = value);
              _search(delay: true);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('Все'),
                  selected: _difficulty == null,
                  onSelected: (selected) {
                    if (selected) _select(null);
                  },
                ),
                for (final difficulty in Difficulty.values)
                  ChoiceChip(
                    label: Text(difficultyLabel(difficulty)),
                    selected: _difficulty == difficulty,
                    onSelected: (selected) {
                      if (selected) _select(difficulty);
                    },
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                viewModel.usesServerSearch
                    ? 'Загружено: ${visibleRoutes.length}'
                    : 'Совпадений: ${visibleRoutes.length}',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              TextButton.icon(
                onPressed: _resetFilters,
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Сбросить'),
              ),
            ],
          ),
        ),
      ],
    );

    final content = <Widget>[
      if (viewModel.isLoading)
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Загрузка каталога',
            ),
          ),
        )
      else if (viewModel.status == CatalogStatus.error)
        SliverFillRemaining(
          hasScrollBody: false,
          child: _MessagePane(
            icon: Icons.cloud_off_outlined,
            title: 'Не удалось загрузить каталог',
            message: viewModel.errorMessage ?? 'Проверьте соединение.',
            action: FilledButton(
              onPressed: viewModel.load,
              child: const Text('Повторить'),
            ),
          ),
        )
      else if (visibleRoutes.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: _MessagePane(
            icon: Icons.search_off_outlined,
            title: 'Ничего не найдено',
            message: 'Измените запрос или сбросьте фильтры.',
            action: OutlinedButton(
              onPressed: _resetFilters,
              child: const Text('Сбросить'),
            ),
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 124 + bottomInset),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              if (index == visibleRoutes.length) {
                return Column(
                  children: [
                    if (viewModel.errorMessage case final message?)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(message),
                      ),
                    if (viewModel.isLoadingMore)
                      const CircularProgressIndicator(
                        semanticsLabel: 'Загрузка следующей страницы',
                      )
                    else
                      OutlinedButton(
                        onPressed: viewModel.loadNext,
                        child: Text(
                          viewModel.errorMessage == null
                              ? 'Загрузить ещё'
                              : 'Повторить загрузку',
                        ),
                      ),
                  ],
                );
              }
              final route = visibleRoutes[index];
              return RouteCard(
                key: ValueKey(route.id),
                route: route,
                onOpen: () => context.pushNamed(
                  'route-details',
                  pathParameters: {'routeId': route.id},
                ),
              );
            }, childCount: visibleRoutes.length + (viewModel.hasMore ? 1 : 0)),
          ),
        ),
    ];

    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(child: header),
        ...content,
      ],
    );
  }

  void _search({bool delay = false}) {
    _searchDelay?.cancel();
    final model = context.read<CatalogViewModel>();
    if (!model.usesServerSearch) return;
    if (delay) {
      _searchDelay = Timer(const Duration(milliseconds: 220), () {
        if (mounted) {
          unawaited(
            context.read<CatalogViewModel>().changeSearch(_query, _difficulty),
          );
        }
      });
    } else {
      unawaited(model.changeSearch(_query, _difficulty));
    }
  }

  void _select(Difficulty? difficulty) {
    setState(() => _difficulty = difficulty);
    _search();
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _difficulty = null;
    });
    _search();
  }
}

class _MessagePane extends StatelessWidget {
  const _MessagePane({
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            action,
          ],
        ),
      ),
    );
  }
}
