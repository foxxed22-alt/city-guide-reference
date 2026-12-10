import 'quest_route.dart';

String? hardRouteDurationError(Difficulty difficulty, int? minutes) {
  if (difficulty == Difficulty.hard && (minutes == null || minutes < 30)) {
    return 'Сложный маршрут требует не менее 30 минут.';
  }
  return null;
}
