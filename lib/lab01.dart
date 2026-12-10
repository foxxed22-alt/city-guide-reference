import 'package:flutter/material.dart';

import 'src/app/theme.dart';
import 'src/models/quest_route.dart';
import 'src/ui/route_card.dart';

void main() {
  const unknown = bool.fromEnvironment('QUEST_LAB01_UNKNOWN');
  const route = QuestRoute(
    id: 'market-secrets',
    title: 'Секреты старого рынка',
    district: 'Торговые ряды',
    difficulty: Difficulty.medium,
    estimatedMinutes: unknown ? null : 25,
  );
  runApp(
    MaterialApp(
      title: 'Городской квест',
      debugShowCheckedModeBanner: false,
      theme: buildQuestTheme(Brightness.light),
      darkTheme: buildQuestTheme(Brightness.dark),
      home: Scaffold(
        appBar: AppBar(title: const Text('Городской квест')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [RouteCard(route: route, onOpen: () {})],
        ),
      ),
    ),
  );
}
