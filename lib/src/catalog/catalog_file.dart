import 'dart:io';

import '../models/quest_route.dart';
import 'catalog_json.dart';

Future<List<QuestRoute>> loadCatalog(File file) async {
  final source = await file.readAsString();
  return decodeCatalog(source);
}
