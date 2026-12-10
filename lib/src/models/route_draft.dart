import 'quest_route.dart';

class RouteDraft {
  const RouteDraft({
    required this.title,
    required this.district,
    required this.difficulty,
    this.estimatedMinutes,
  });

  final String title;
  final String district;
  final Difficulty difficulty;
  final int? estimatedMinutes;
}
