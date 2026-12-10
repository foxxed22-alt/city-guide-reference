import '../models/quest_route.dart';
import '../models/route_draft.dart';
import 'local_route_data_source.dart';
import 'route_repository.dart';

class LocalRouteRepository implements RouteRepository {
  const LocalRouteRepository(this.source);

  final LocalRouteDataSource source;

  @override
  Future<List<QuestRoute>> list() => source.list();

  @override
  Future<QuestRoute> create(RouteDraft draft) => source.create(draft);

  @override
  Future<QuestRoute> update(String id, RouteDraft draft) =>
      source.update(id, draft);

  @override
  Future<void> delete(String id) => source.delete(id);
}
