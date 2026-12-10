import '../models/quest_route.dart';

List<QuestRoute> selectShortRoutes(
  List<QuestRoute> routes, {
  required int maxMinutes,
  String? district,
}) {
  final selected = routes.where((route) {
    final minutes = route.estimatedMinutes;
    if (minutes == null || minutes > maxMinutes) return false;
    if (district != null && route.district != district) return false;
    return true;
  }).toList();

  selected.sort((a, b) {
    final byDuration = a.estimatedMinutes!.compareTo(b.estimatedMinutes!);
    return byDuration == 0 ? a.id.compareTo(b.id) : byDuration;
  });
  return selected;
}

List<QuestRoute> filterCatalog(
  List<QuestRoute> routes, {
  required String query,
  Difficulty? difficulty,
}) {
  final normalizedQuery = query.trim().toLowerCase();
  return routes.where((route) {
    if (difficulty != null && route.difficulty != difficulty) return false;
    if (normalizedQuery.isEmpty) return true;
    return route.title.toLowerCase().contains(normalizedQuery) ||
        route.district.toLowerCase().contains(normalizedQuery);
  }).toList();
}

Set<String> catalogDistricts(List<QuestRoute> routes) =>
    routes.map((route) => route.district).toSet();

Map<String, QuestRoute> indexRoutesById(List<QuestRoute> routes) =>
    <String, QuestRoute>{for (final route in routes) route.id: route};
