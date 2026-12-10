import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:city_quest/src/app/theme.dart';
import 'package:city_quest/optional/route_map.dart';
import 'package:city_quest/optional/route_share.dart';
import 'package:city_quest/src/models/quest_route.dart';
import 'package:city_quest/src/ui/route_card.dart';
import 'package:city_quest/src/ui/route_details_body.dart';

const _title = 'Секреты старого рынка';
const _longTitle = 'Секреты старого рынка и забытые вывески торговых рядов';
const _district = 'Торговые ряды';

QuestRoute _route(int? minutes, {String title = _title}) => QuestRoute(
  id: 'market-secrets',
  title: title,
  district: _district,
  difficulty: Difficulty.medium,
  estimatedMinutes: minutes,
);

Widget _frame(
  GlobalKey key,
  Widget body, {
  double scale = 1,
  bool dark = false,
}) {
  final theme = buildQuestTheme(dark ? Brightness.dark : Brightness.light);
  return RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: 'LabCapture'),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('Городской квест')),
        body: body,
      ),
    ),
  );
}

void main() {
  testWidgets('Сохранить кадры настоящих Flutter-виджетов', (tester) async {
    final font = Platform.environment['QUEST_SCREENSHOT_FONT'];
    final destination = Platform.environment['QUEST_SCREENSHOT_DIR'];
    if (font == null || destination == null) {
      throw StateError(
        'Задайте QUEST_SCREENSHOT_FONT и QUEST_SCREENSHOT_DIR перед запуском.',
      );
    }
    await tester.runAsync(() async {
      final loader = FontLoader('LabCapture')
        ..addFont(File(font).readAsBytes().then(ByteData.sublistView));
      await loader.load();
      if (Platform.environment['QUEST_SCREENSHOT_ICONS'] case final iconFont?) {
        final icons = FontLoader('MaterialIcons')
          ..addFont(File(iconFont).readAsBytes().then(ByteData.sublistView));
        await icons.load();
      }
    });
    tester.view.physicalSize = const Size(840, 620);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final key = GlobalKey();
    Future<void> capture(String name) async {
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await Directory(destination).create(recursive: true);
        await File('$destination/$name.png').writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        image.dispose();
      });
    }

    for (final (minutes, label, name) in [
      (25, 'Около 25 мин', '01-q01-25-min'),
      (null, 'Время прохождения пока неизвестно', '01-q01-unknown'),
    ]) {
      await tester.pumpWidget(
        _frame(
          key,
          ListView(
            padding: const EdgeInsets.all(16),
            children: [RouteCard(route: _route(minutes), onOpen: () {})],
          ),
        ),
      );
      expect(find.textContaining(label), findsOneWidget);
      await capture(name);
    }

    tester.view.physicalSize = const Size(840, 1350);
    await tester.pumpWidget(
      _frame(
        key,
        RouteDetailsBody(
          route: _route(25, title: _longTitle),
          actions: const [
            RouteShareButton(
              routeId: 'market-secrets',
              title: _longTitle,
              district: _district,
            ),
          ],
        ),
        scale: 2,
        dark: true,
      ),
    );
    expect(find.text(_longTitle), findsOneWidget);
    await capture('14-q01-200-percent');
    final shareButton = find.text('Поделиться маршрутом');
    await tester.scrollUntilVisible(shareButton, 140);
    expect(
      tester
          .widget<FilledButton>(
            find.ancestor(of: shareButton, matching: find.byType(FilledButton)),
          )
          .onPressed,
      isNotNull,
    );
    await capture('14-q01-share-200-percent');

    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final mapFixture = await tester.runAsync(() async {
      final routes =
          jsonDecode(await File('assets/map/routes.json').readAsString())
              as Map<String, dynamic>;
      return jsonEncode(routes['market-secrets']);
    });
    tester.view.physicalSize = const Size(840, 960);
    for (final (id, shouldShowPoints, label, name) in [
      ('market-secrets', true, 'Ворота старого рынка', '14a-q01-points'),
      (
        'courtyard-signs',
        false,
        'Геометрия маршрута недоступна',
        '14a-missing-geometry',
      ),
    ]) {
      await tester.pumpWidget(
        _frame(
          key,
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              RouteMapView(
                routeId: id,
                title: shouldShowPoints ? _title : 'Знаки старых дворов',
                loadGeoJson: (_) async => shouldShowPoints ? mapFixture : null,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(label), findsOneWidget);
      await capture(name);
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
