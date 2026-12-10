import 'dart:convert';

import '../models/quest_route.dart';

List<QuestRoute> decodeCatalog(String source) {
  final Object? page = jsonDecode(source);
  if (page is! Map<String, dynamic>) {
    throw const FormatException('Корень JSON должен быть объектом');
  }
  final Object? items = page['items'];
  if (items is! List) {
    throw const FormatException('items должен быть массивом');
  }

  final routes = <QuestRoute>[];
  final seenIds = <String>{};
  for (var index = 0; index < items.length; index++) {
    final item = items[index];
    if (item is! Map<String, dynamic>) {
      throw FormatException('items[$index]: нужен объект');
    }

    final id = _requiredString(item, 'id', index);
    final title = _requiredString(item, 'title', index);
    final district = _requiredString(item, 'district', index);
    final difficulty = _parseDifficulty(item['difficulty'], index);
    final estimatedMinutes = parseEstimatedMinutes(
      item['estimated_minutes'],
      index,
    );

    if (!seenIds.add(id)) {
      throw FormatException('items[$index].id: повторяющийся ID "$id"');
    }
    routes.add(
      QuestRoute(
        id: id,
        title: title,
        district: district,
        difficulty: difficulty,
        estimatedMinutes: estimatedMinutes,
      ),
    );
  }
  return routes;
}

String _requiredString(Map<String, dynamic> item, String key, int index) {
  final value = item[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('items[$index].$key: нужна непустая строка');
  }
  return value.trim();
}

Difficulty _parseDifficulty(Object? value, int index) {
  if (value is String) {
    switch (value) {
      case 'easy':
        return Difficulty.easy;
      case 'medium':
        return Difficulty.medium;
      case 'hard':
        return Difficulty.hard;
    }
  }
  throw FormatException(
    'items[$index].difficulty: нужно easy, medium или hard',
  );
}

int? parseEstimatedMinutes(Object? rawMinutes, int index) {
  if (rawMinutes == null) return null;
  if (rawMinutes is int && rawMinutes > 0) return rawMinutes;
  throw FormatException(
    'items[$index].estimated_minutes: нужно целое число больше 0',
  );
}

String difficultyJsonName(Difficulty difficulty) => difficulty.name;

Difficulty difficultyFromJsonName(String value) {
  for (final difficulty in Difficulty.values) {
    if (difficulty.name == value) return difficulty;
  }
  throw FormatException('Неизвестная сложность "$value"');
}
