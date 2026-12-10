enum Difficulty { easy, medium, hard }

class QuestRoute {
  const QuestRoute({
    required this.id,
    required this.title,
    required this.district,
    required this.difficulty,
    this.estimatedMinutes,
  });

  final String id;
  final String title;
  final String district;
  final Difficulty difficulty;
  final int? estimatedMinutes;
}
