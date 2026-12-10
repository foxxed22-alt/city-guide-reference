import 'dart:async';
import 'dart:convert';

/// Loads the GeoJSON FeatureCollection for [routeId].
///
/// Return null when the route exists but has no geometry yet (for example a
/// 404 from the geometry endpoint). Throw when loading or parsing cannot be
/// attempted at all.
typedef RouteGeoJsonLoader = Future<String?> Function(String routeId);

/// Geographic position in GeoJSON order: longitude first, latitude second.
class GeoPoint {
  const GeoPoint({required this.longitude, required this.latitude});

  final double longitude;
  final double latitude;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GeoPoint &&
          longitude == other.longitude &&
          latitude == other.latitude;

  @override
  int get hashCode => Object.hash(longitude, latitude);

  @override
  String toString() => 'GeoPoint(lon: $longitude, lat: $latitude)';
}

class RouteLineGeometry {
  const RouteLineGeometry({required this.id, required this.points});

  final String? id;
  final List<GeoPoint> points;

  bool get isValid => points.length >= 2;
}

class RouteCheckpointGeometry {
  const RouteCheckpointGeometry({
    required this.id,
    required this.title,
    required this.position,
    required this.point,
    required this.sourceIndex,
  });

  final String? id;
  final String? title;
  final int? position;
  final GeoPoint point;
  final int sourceIndex;

  int get displayOrder => position ?? sourceIndex + 1;
}

/// Route geometry parsed from the small GeoJSON subset used by the lab:
/// LineString features with kind=route and Point features with
/// kind=checkpoint.
class RouteMapGeometry {
  const RouteMapGeometry({
    required this.lines,
    required this.checkpoints,
    this.warnings = const [],
  });

  final List<RouteLineGeometry> lines;
  final List<RouteCheckpointGeometry> checkpoints;
  final List<String> warnings;

  bool get hasRouteLine => lines.any((line) => line.isValid);
  bool get isEmpty => cameraPoints.isEmpty;

  List<GeoPoint> get cameraPoints => [
    for (final line in lines)
      if (line.isValid) ...line.points,
    for (final checkpoint in checkpoints) checkpoint.point,
  ];

  factory RouteMapGeometry.parse(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('Геометрия не является JSON: ${error.message}');
    }
    if (decoded is! Map || decoded['type'] != 'FeatureCollection') {
      throw const FormatException('Ожидался GeoJSON FeatureCollection.');
    }
    return RouteMapGeometry.fromFeatureCollection(decoded);
  }

  factory RouteMapGeometry.fromFeatureCollection(Map<dynamic, dynamic> json) {
    final features = json['features'];
    if (features is! List) {
      throw const FormatException('У FeatureCollection нет массива features.');
    }

    final lines = <RouteLineGeometry>[];
    final checkpoints = <RouteCheckpointGeometry>[];
    final warnings = <String>[];
    final checkpointIds = <String>{};

    for (var index = 0; index < features.length; index++) {
      final feature = features[index];
      if (feature is! Map) {
        warnings.add('Объект $index пропущен: это не Feature.');
        continue;
      }
      final propertiesValue = feature['properties'];
      final properties = propertiesValue is Map
          ? propertiesValue
          : const <dynamic, dynamic>{};
      final geometry = feature['geometry'];
      if (geometry is! Map) {
        warnings.add('Объект $index пропущен: нет geometry.');
        continue;
      }

      final kind = properties['kind'];
      final id = _readId(feature['id']) ?? _readId(properties['id']);
      if (kind == 'route' && geometry['type'] == 'LineString') {
        final points = _readLine(geometry['coordinates']);
        if (points == null) {
          warnings.add(
            'Линия ${id ?? index} пропущена: нужны минимум две корректные позиции [longitude, latitude].',
          );
        } else {
          lines.add(RouteLineGeometry(id: id, points: points));
        }
      } else if (kind == 'checkpoint' && geometry['type'] == 'Point') {
        final point = _readPoint(geometry['coordinates']);
        if (point == null) {
          warnings.add(
            'Точка ${id ?? index} пропущена: координаты должны быть [longitude, latitude].',
          );
          continue;
        }
        if (id == null) {
          warnings.add(
            'Точка $index не имеет id; связывание с карточкой невозможно.',
          );
        } else if (!checkpointIds.add(id)) {
          warnings.add('Повторяющийся id точки $id пропущен.');
          continue;
        }
        checkpoints.add(
          RouteCheckpointGeometry(
            id: id,
            title: _readText(properties['title']),
            position: _readPosition(properties['position']),
            point: point,
            sourceIndex: index,
          ),
        );
      }
    }

    checkpoints.sort((a, b) {
      final aPosition = a.position;
      final bPosition = b.position;
      if (aPosition != null && bPosition != null) {
        final byPosition = aPosition.compareTo(bPosition);
        if (byPosition != 0) return byPosition;
      } else if (aPosition != null) {
        return -1;
      } else if (bPosition != null) {
        return 1;
      }
      return a.sourceIndex.compareTo(b.sourceIndex);
    });

    return RouteMapGeometry(
      lines: lines,
      checkpoints: checkpoints,
      warnings: warnings,
    );
  }

  static String? _readId(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    if (value is num) return value.toString();
    return null;
  }

  static String? _readText(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    return null;
  }

  static int? _readPosition(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static GeoPoint? _readPoint(Object? coordinates) {
    if (coordinates is! List || coordinates.length < 2) return null;
    final longitude = coordinates[0];
    final latitude = coordinates[1];
    if (longitude is! num || latitude is! num) return null;
    if (!longitude.isFinite || !latitude.isFinite) return null;
    if (longitude < -180 || longitude > 180) return null;
    if (latitude < -90 || latitude > 90) return null;
    return GeoPoint(
      longitude: longitude.toDouble(),
      latitude: latitude.toDouble(),
    );
  }

  static List<GeoPoint>? _readLine(Object? coordinates) {
    if (coordinates is! List) return null;
    final points = <GeoPoint>[];
    for (final coordinate in coordinates) {
      final point = _readPoint(coordinate);
      if (point == null) return null;
      points.add(point);
    }
    if (points.length < 2) return null;
    return points;
  }
}
