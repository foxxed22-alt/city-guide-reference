import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'src/app/city_quest_app.dart';
import 'src/catalog/catalog_asset.dart';
import 'src/catalog/catalog_view_model.dart';
import 'src/data/local_route_repository.dart';
import 'src/data/memory_route_service.dart';
import 'src/models/quest_route.dart';
import 'src/navigation/app_router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  List<QuestRoute> seedRoutes;
  try {
    seedRoutes = await loadBundledCatalog(rootBundle);
  } catch (error) {
    debugPrint('Не удалось загрузить учебный каталог: $error');
    runApp(const CatalogStartupErrorApp());
    return;
  }

  final source = MemoryRouteService(seedRoutes);
  final repository = LocalRouteRepository(source);
  final viewModel = CatalogViewModel(repository);
  final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);
  final router = createRouter();

  unawaited(viewModel.load());
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<CatalogViewModel>.value(value: viewModel),
        ListenableProvider<ValueNotifier<ThemeMode>>.value(value: themeMode),
      ],
      child: CityQuestApp(router: router, themeMode: themeMode),
    ),
  );
}

class CatalogStartupErrorApp extends StatelessWidget {
  const CatalogStartupErrorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Не удалось загрузить учебный каталог',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
