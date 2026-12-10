import '../models/quest_route.dart';

String formatDuration(int? minutes) {
  if (minutes == null) return 'Время прохождения пока неизвестно';
  return 'Около $minutes мин';
}

String difficultyLabel(Difficulty difficulty) {
  switch (difficulty) {
    case Difficulty.easy:
      return 'Легко';
    case Difficulty.medium:
      return 'Средне';
    case Difficulty.hard:
      return 'Сложно';
  }
}
