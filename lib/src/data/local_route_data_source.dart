import '../models/quest_route.dart';
import '../models/route_draft.dart';

abstract interface class LocalRouteDataSource {
  Future<List<QuestRoute>> list();
  Future<QuestRoute> create(RouteDraft draft);
  Future<QuestRoute> update(String id, RouteDraft draft);
  Future<void> delete(String id);
}
