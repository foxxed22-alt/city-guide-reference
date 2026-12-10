import 'package:flutter/services.dart';

import '../models/quest_route.dart';
import 'catalog_json.dart';

const bundledCatalogPath = 'assets/catalog/page.json';

Future<List<QuestRoute>> loadBundledCatalog(AssetBundle bundle) async {
  final source = await bundle.loadString(bundledCatalogPath);
  return decodeCatalog(source);
}
