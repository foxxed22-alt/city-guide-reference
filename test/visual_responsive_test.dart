import 'package:city_quest/src/app/theme.dart';
import 'package:city_quest/src/catalog/catalog_view_model.dart';
import 'package:city_quest/src/data/local_route_repository.dart';
import 'package:city_quest/src/data/memory_route_service.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:city_quest/src/ui/catalog_screen.dart';
import 'package:city_quest/src/ui/route_card.dart';
import 'package:city_quest/src/ui/route_details_body.dart';
import 'package:city_quest/src/ui/route_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const route = QuestRoute(
  id: 'market-secrets',
  title: 'Секреты старого рынка и забытые вывески торговых рядов',
  district: 'Торговые ряды',
  difficulty: Difficulty.medium,
  estimatedMinutes: 25,
);

Widget largeText(Widget child, {bool dark = false, double keyboardInset = 0}) =>
    MaterialApp(
      theme: buildQuestTheme(dark ? Brightness.dark : Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(2),
          viewInsets: EdgeInsets.only(bottom: keyboardInset),
        ),
        child: child!,
      ),
      home: child,
    );

void narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(640, 1400);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('catalog does not overflow at 320 logical width and 2x text', (
    tester,
  ) async {
    narrow(tester);
    final model = CatalogViewModel(
      LocalRouteRepository(MemoryRouteService([route])),
    );
    addTearDown(model.dispose);
    await model.load();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogViewModel>.value(value: model),
          ListenableProvider<ValueNotifier<ThemeMode>>.value(
            value: ValueNotifier(ThemeMode.dark),
          ),
        ],
        child: largeText(const CatalogScreen(), dark: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('catalog scrolls as one block when keyboard is open', (
    tester,
  ) async {
    narrow(tester);
    final model = CatalogViewModel(
      LocalRouteRepository(MemoryRouteService([route])),
    );
    addTearDown(model.dispose);
    await model.load();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogViewModel>.value(value: model),
          ListenableProvider<ValueNotifier<ThemeMode>>.value(
            value: ValueNotifier(ThemeMode.dark),
          ),
        ],
        child: largeText(const CatalogScreen(), dark: true, keyboardInset: 520),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('card and details wrap long Q01 text at 2x without overflow', (
    tester,
  ) async {
    narrow(tester);
    await tester.pumpWidget(
      largeText(
        Scaffold(
          body: ListView(
            children: [
              RouteCard(route: route, onOpen: () {}),
              SizedBox(height: 620, child: RouteDetailsBody(route: route)),
            ],
          ),
        ),
        dark: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('form actions fit narrow width and 2x text', (tester) async {
    narrow(tester);
    final model = CatalogViewModel(
      LocalRouteRepository(MemoryRouteService(const [])),
    );
    addTearDown(model.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogViewModel>.value(
        value: model,
        child: largeText(const RouteFormScreen.create(), dark: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
