import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'route_geojson.dart';

/// Fixture-backed [RouteGeoJsonLoader].
///
/// The default asset is a JSON object keyed by route id:
///
/// ```json
/// {
///   "market-secrets": {"type": "FeatureCollection", "features": []}
/// }
/// ```
///
/// A direct FeatureCollection is also accepted when one of its route features
/// refers to the requested id.
class AssetRouteGeoJsonLoader {
  const AssetRouteGeoJsonLoader({this.assetPath = 'assets/map/routes.json'});

  final String assetPath;

  Future<String?> call(String routeId) async {
    final source = await rootBundle.loadString(assetPath);
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw FormatException('$assetPath должен содержать JSON-объект.');
    }

    if (decoded['type'] == 'FeatureCollection') {
      return _mentionsRoute(decoded, routeId) ? source : null;
    }

    final entry = decoded[routeId];
    if (entry == null) return null;
    if (entry is! Map || entry['type'] != 'FeatureCollection') {
      throw FormatException(
        'Запись $routeId в $assetPath должна быть FeatureCollection.',
      );
    }
    return jsonEncode(entry);
  }

  static bool _mentionsRoute(Map<dynamic, dynamic> collection, String routeId) {
    final features = collection['features'];
    if (features is! List) return false;
    for (final feature in features) {
      if (feature is! Map) continue;
      final properties = feature['properties'];
      if (feature['id'] == routeId) return true;
      if (properties is Map &&
          (properties['routeId'] == routeId ||
              properties['route_id'] == routeId)) {
        return true;
      }
    }
    return false;
  }
}
