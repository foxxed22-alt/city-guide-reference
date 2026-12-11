import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre/maplibre.dart';

import 'route_geojson.dart';

enum _GeometryLoadStatus { loading, ready, missing, error }

/// Model-independent route map panel.
///
/// The host decides where the GeoJSON comes from through [loadGeoJson]. The
/// component itself only understands the documented GeoJSON subset and never
/// imports the rest of the project model.
class RouteMapView extends StatefulWidget {
  const RouteMapView({
    super.key,
    required this.routeId,
    required this.title,
    required this.loadGeoJson,
    this.styleAsset = 'assets/map/style.json',
    this.height = 360,
  });

  final String routeId;
  final String title;
  final RouteGeoJsonLoader loadGeoJson;
  final String styleAsset;
  final double height;

  @override
  State<RouteMapView> createState() => _RouteMapViewState();
}

class _RouteMapViewState extends State<RouteMapView> {
  _GeometryLoadStatus _status = _GeometryLoadStatus.loading;
  RouteMapGeometry? _geometry;
  int _loadGeneration = 0;
  int _mapReset = 0;
  String? _style;
  Timer? _styleTimeout;
  MapController? _controller;
  bool _basemapError = false;

  @override
  void initState() {
    super.initState();
    _startLoad();
  }

  @override
  void didUpdateWidget(covariant RouteMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeId != widget.routeId) _startLoad();
  }

  void _startLoad({bool markDirty = false}) {
    final generation = ++_loadGeneration;
    void assign() {
      _status = _GeometryLoadStatus.loading;
      _geometry = null;
      _style = null;
      _basemapError = false;
    }

    if (markDirty) {
      setState(assign);
    } else {
      assign();
    }
    _styleTimeout?.cancel();
    unawaited(_loadGeometry(generation));
  }

  Future<void> _loadGeometry(int generation) async {
    try {
      final source = await widget.loadGeoJson(widget.routeId);
      if (!mounted || generation != _loadGeneration) return;
      if (source == null) {
        setState(() => _status = _GeometryLoadStatus.missing);
        return;
      }

      final parsed = RouteMapGeometry.parse(source);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        if (parsed.isEmpty) {
          _status = _GeometryLoadStatus.missing;
          _geometry = null;
        } else {
          _status = _GeometryLoadStatus.ready;
          _geometry = parsed;
        }
      });
      if (!parsed.isEmpty && _supportsMap) unawaited(_loadStyle(generation));
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _status = _GeometryLoadStatus.error;
        _geometry = null;
      });
    }
  }

  void _retryLoad() => _startLoad(markDirty: true);

  bool get _supportsMap =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _retryBasemap() {
    setState(() {
      _mapReset++;
      _style = null;
      _basemapError = false;
    });
    unawaited(_loadStyle(_loadGeneration));
  }

  Future<void> _loadStyle(int generation) async {
    final reset = _mapReset;
    bool isCurrent() =>
        mounted && generation == _loadGeneration && reset == _mapReset;
    try {
      final style = await rootBundle.loadString(widget.styleAsset);
      if (!isCurrent()) return;
      final center = _geometry!.cameraPoints.first;
      final json = jsonDecode(style) as Map<String, dynamic>;
      final sources = json['sources'] as Map<String, dynamic>;
      final source = sources['openfreemap'] as Map<String, dynamic>;
      final template = (source['tiles'] as List).first as String;
      const zoom = 14;
      const tiles = 1 << zoom;
      final x = ((center.longitude + 180) * tiles / 360).floor().clamp(
        0,
        tiles - 1,
      );
      final radians = center.latitude.clamp(-85.0, 85.0) * math.pi / 180;
      final y =
          ((1 - math.log(math.tan(radians) + 1 / math.cos(radians)) / math.pi) *
                  tiles /
                  2)
              .floor()
              .clamp(0, tiles - 1);
      final uri = Uri.parse(
        template
            .replaceAll('{z}', '$zoom')
            .replaceAll('{x}', '$x')
            .replaceAll('{y}', '$y'),
      );
      setState(() => _style = style);
      _styleTimeout?.cancel();
      _styleTimeout = Timer(const Duration(seconds: 12), () {
        if (isCurrent()) setState(() => _basemapError = true);
      });
      final client = http.Client();
      try {
        final response = await client
            .head(uri)
            .timeout(const Duration(seconds: 8));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (isCurrent()) setState(() => _basemapError = true);
        }
      } finally {
        client.close();
      }
    } catch (_) {
      if (isCurrent()) setState(() => _basemapError = true);
    }
  }

  void _handleStyleLoaded(LngLatBounds bounds) {
    _styleTimeout?.cancel();
    final controller = _controller;
    final hasExtent =
        bounds.longitudeEast != bounds.longitudeWest ||
        bounds.latitudeNorth != bounds.latitudeSouth;
    if (hasExtent && controller != null) {
      unawaited(
        controller
            .fitBounds(
              bounds: bounds,
              padding: const EdgeInsets.fromLTRB(44, 44, 44, 62),
              nativeDuration: const Duration(milliseconds: 350),
            )
            .catchError((Object error) {
              if (mounted) setState(() => _basemapError = true);
            }),
      );
    }
  }

  @override
  void dispose() {
    _styleTimeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    switch (_status) {
      case _GeometryLoadStatus.loading:
        return _panel(
          context,
          icon: Icons.map_outlined,
          title: 'Загрузка геометрии маршрута',
          child: const Padding(
            padding: EdgeInsets.only(top: 14),
            child: LinearProgressIndicator(
              semanticsLabel: 'Загрузка геометрии маршрута',
            ),
          ),
        );
      case _GeometryLoadStatus.missing:
        return _panel(
          context,
          icon: Icons.map_outlined,
          title: 'Геометрия маршрута недоступна',
          message:
              'Для этой записи пока нет пригодной линии или точек. Карточка остаётся читаемой, но карту открыть нельзя.',
          action: OutlinedButton(
            onPressed: _retryLoad,
            child: const Text('Проверить ещё раз'),
          ),
        );
      case _GeometryLoadStatus.error:
        return _panel(
          context,
          icon: Icons.error_outline,
          title: 'Не удалось показать геометрию',
          message:
              'Загрузка или разбор GeoJSON завершились ошибкой. Проверьте сеть, fixture и порядок координат [longitude, latitude].',
          action: OutlinedButton(
            onPressed: _retryLoad,
            child: const Text('Повторить'),
          ),
        );
      case _GeometryLoadStatus.ready:
        return _buildReady(context, _geometry!);
    }
  }

  Widget _buildReady(BuildContext context, RouteMapGeometry geometry) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildMapSurface(context, geometry),
        const SizedBox(height: 12),
        if (geometry.warnings.isNotEmpty)
          _GeometryWarnings(warnings: geometry.warnings),
        _CheckpointList(checkpoints: geometry.checkpoints),
      ],
    );
  }

  Widget _buildMapSurface(BuildContext context, RouteMapGeometry geometry) {
    if (!_supportsMap) {
      return _panel(
        context,
        icon: Icons.map_outlined,
        title: 'Геометрия маршрута',
        message:
            'Интерактивная подложка доступна на Android и iOS. '
            'Ниже приведены точки учебной прогулки.',
      );
    }
    final style = _style;
    if (style == null) {
      return _basemapError
          ? _BasemapBlocked(onRetry: _retryBasemap)
          : const LinearProgressIndicator(semanticsLabel: 'Загрузка подложки');
    }

    final cameraPoints = [
      for (final point in geometry.cameraPoints)
        Geographic(lon: point.longitude, lat: point.latitude),
    ];

    final bounds = LngLatBounds.fromPoints(cameraPoints);
    final center = Geographic(
      lon: (bounds.longitudeWest + bounds.longitudeEast) / 2,
      lat: (bounds.latitudeSouth + bounds.latitudeNorth) / 2,
    );

    return SizedBox(
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Semantics(
                label: 'Интерактивная карта маршрута ${widget.title}',
                child: MapLibreMap(
                  key: ValueKey('route-map-${widget.routeId}-$_mapReset'),
                  options: MapOptions(
                    initStyle: style,
                    initCenter: center,
                    initZoom: cameraPoints.length == 1 ? 16 : 14,
                    minZoom: 2,
                    maxZoom: 19,
                  ),
                  layers: _layersFor(geometry),
                  children: const [SourceAttribution(keepExpanded: true)],
                  onMapCreated: (controller) => _controller = controller,
                  onStyleLoaded: (_) => _handleStyleLoaded(bounds),
                ),
              ),
              if (_basemapError)
                Positioned(
                  top: 8,
                  left: 8,
                  right: 8,
                  child: _BasemapWarning(onRetry: _retryBasemap),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Layer> _layersFor(RouteMapGeometry geometry) {
    final lineFeatures = <Feature<LineString>>[
      for (final line in geometry.lines)
        if (line.isValid)
          Feature<LineString>(
            id: line.id,
            geometry: LineString.from([
              for (final point in line.points)
                Geographic(lon: point.longitude, lat: point.latitude),
            ]),
            properties: <String, dynamic>{
              'kind': 'route',
              if (line.id != null) 'id': line.id,
            },
          ),
    ];
    final pointFeatures = <Feature<Point>>[
      for (final checkpoint in geometry.checkpoints)
        Feature<Point>(
          id: checkpoint.id,
          geometry: Point(
            Geographic(
              lon: checkpoint.point.longitude,
              lat: checkpoint.point.latitude,
            ),
          ),
          properties: <String, dynamic>{
            'kind': 'checkpoint',
            if (checkpoint.title != null) 'title': checkpoint.title,
            if (checkpoint.position != null) 'position': checkpoint.position,
          },
        ),
    ];

    return <Layer>[
      if (lineFeatures.isNotEmpty) ...[
        PolylineLayer(
          polylines: lineFeatures,
          color: const Color(0xFFFFFFFF),
          width: 8,
        ),
        PolylineLayer(
          polylines: lineFeatures,
          color: const Color(0xFF6A1B9A),
          width: 4,
        ),
      ],
      if (pointFeatures.isNotEmpty)
        CircleLayer(
          points: pointFeatures,
          radius: 7,
          color: const Color(0xFFFFFFFF),
          strokeColor: const Color(0xFF6A1B9A),
          strokeWidth: 3,
        ),
    ];
  }

  Widget _panel(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? message,
    Widget? child,
    Widget? action,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          if (message != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(message),
            ),
          ?child,
          if (action != null)
            Padding(padding: const EdgeInsets.only(top: 12), child: action),
        ],
      ),
    );
  }
}

class _GeometryWarnings extends StatelessWidget {
  const _GeometryWarnings({required this.warnings});

  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Проверьте геометрию:',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          for (final warning in warnings) Text('• $warning'),
        ],
      ),
    );
  }
}

class _CheckpointList extends StatelessWidget {
  const _CheckpointList({required this.checkpoints});

  final List<RouteCheckpointGeometry> checkpoints;

  @override
  Widget build(BuildContext context) {
    if (checkpoints.isEmpty) {
      return const Text('Контрольные точки в геометрии не пришли.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Точки в порядке показа',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        for (final checkpoint in checkpoints)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${checkpoint.displayOrder}.'),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    checkpoint.title ??
                        'Контрольная точка ${checkpoint.displayOrder}',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _BasemapBlocked extends StatelessWidget {
  const _BasemapBlocked({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xF7FAFAFA),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 34),
              const SizedBox(height: 10),
              Text(
                'Подложка карты недоступна',
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              const Text(
                'Стиль или тайлы не загрузились при первом открытии. Геометрия и список точек остаются доступны ниже; это не подтверждает офлайн-загрузку района.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onRetry,
                child: const Text('Повторить загрузку'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BasemapWarning extends StatelessWidget {
  const _BasemapWarning({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: const Color(0xFFFDF7E2),
        elevation: 2,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Часть подложки не загрузилась. Уже показанные тайлы могут остаться на экране; новые участки могут быть недоступны.',
              ),
              TextButton(onPressed: onRetry, child: const Text('Повторить')),
            ],
          ),
        ),
      ),
    );
  }
}
