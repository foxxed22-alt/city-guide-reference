import 'package:flutter/foundation.dart';

import '../../data/quest_api.dart';
import '../../runtime/catalog_sources.dart';
import '../data/route_repository.dart';
import '../models/quest_route.dart';
import '../models/route_draft.dart';
import '../models/quest_rules.dart';

enum CatalogStatus { initial, loading, data, empty, error }

class CatalogViewModel extends ChangeNotifier {
  CatalogViewModel(this.repository);

  final RouteRepository repository;

  CatalogStatus _status = CatalogStatus.initial;
  List<QuestRoute> _routes = List.unmodifiable(const <QuestRoute>[]);
  String? _errorMessage;
  bool _isSaving = false;
  bool _isLoading = false;
  bool _disposed = false;
  int _readGeneration = 0;
  bool _isLoadingMore = false;
  int? _nextOffset;
  String _query = '';
  Difficulty? _difficulty;
  final _byId = <String, QuestRoute>{};
  Map<String, String> _fieldErrors = const {};
  QuestRoute? _lastSaved;

  CatalogStatus get status => _status;
  List<QuestRoute> get routes => _routes;
  String? get errorMessage => _errorMessage;
  bool get isSaving => _isSaving;
  bool get isLoading => _isLoading;

  bool get isLoadingMore => _isLoadingMore;
  bool get hasMore => _nextOffset != null;
  bool get usesServerSearch => repository is HttpCatalogRepository;
  Map<String, String> get fieldErrors => _fieldErrors;
  QuestRoute? get lastSaved => _lastSaved;

  Future<void> load() => _read();

  Future<void> changeSearch(String query, Difficulty? difficulty) async {
    _query = query;
    _difficulty = difficulty;
    await _read();
  }

  Future<void> loadNext() async {
    if (_isLoading || _isLoadingMore || _nextOffset == null || _disposed) {
      return;
    }
    await _read(offset: _nextOffset!);
  }

  Future<void> _read({int offset = 0}) async {
    if (_disposed) return;
    final generation = ++_readGeneration;
    if (offset == 0) {
      _nextOffset = null;
      _isLoadingMore = false;
      _isLoading = true;
      _status = CatalogStatus.loading;
    } else {
      _isLoadingMore = true;
    }
    _errorMessage = null;
    _notifySafely();
    try {
      final current = repository;
      final page = usesServerSearch && current is PagedRouteRepository
          ? await current.page(
              query: _query,
              difficulty: _difficulty,
              offset: offset,
            )
          : CatalogPage(await current.list(), null);
      if (_disposed || generation != _readGeneration) return;
      final merged = {
        if (offset > 0)
          for (final route in _routes) route.id: route,
        for (final route in page.items) route.id: route,
      };
      _routes = List.unmodifiable(merged.values);
      _nextOffset = page.nextOffset;
      _status = _routes.isEmpty ? CatalogStatus.empty : CatalogStatus.data;
    } catch (error) {
      if (_disposed || generation != _readGeneration) return;
      if (offset == 0) _status = CatalogStatus.error;
      _errorMessage = _userMessage(error);
    } finally {
      if (!_disposed && generation == _readGeneration) {
        _isLoading = false;
        _isLoadingMore = false;
        _notifySafely();
      }
    }
  }

  Future<QuestRoute?> fetchRoute(String id) async {
    final current = repository;
    if (current is! PagedRouteRepository) {
      await load();
      return routeById(id);
    }
    final result = await current.getById(id);
    if (_disposed) return null;
    if (result != null) {
      _byId[id] = result;
    } else {
      _byId.remove(id);
      _routes = List.unmodifiable(_routes.where((route) => route.id != id));
    }
    _notifySafely();
    return result;
  }

  Future<bool> createRoute(RouteDraft draft) async {
    if (_isSaving || _disposed || !_validDraft(draft) || !_beginWrite()) {
      return false;
    }
    try {
      final saved = await repository.create(draft);
      if (_disposed) return false;
      _lastSaved = saved;
      _upsert(saved);
      if (usesServerSearch) await _read();
      return !_disposed;
    } catch (error) {
      if (!_disposed) {
        _errorMessage = _userMessage(error);
        if (error is QuestApiError) {
          _fieldErrors = Map.unmodifiable(error.fields);
        }
      }
      return false;
    } finally {
      _endWrite();
    }
  }

  Future<bool> updateRoute(String id, RouteDraft draft) async {
    if (_isSaving || _disposed || !_validDraft(draft) || !_beginWrite()) {
      return false;
    }
    try {
      final saved = await repository.update(id, draft);
      if (_disposed) return false;
      _lastSaved = saved;
      _upsert(saved);
      if (usesServerSearch) await _read();
      return !_disposed;
    } catch (error) {
      if (!_disposed) {
        _errorMessage = _userMessage(error);
        if (error is QuestApiError) {
          _fieldErrors = Map.unmodifiable(error.fields);
        }
      }
      return false;
    } finally {
      _endWrite();
    }
  }

  Future<bool> deleteRoute(String id) async {
    if (!_beginWrite()) return false;
    try {
      await repository.delete(id);
      if (_disposed) return false;
      _byId.remove(id);
      _routes = List.unmodifiable(_routes.where((route) => route.id != id));
      _refreshDataState();
      if (usesServerSearch) await _read();
      return !_disposed;
    } catch (error) {
      if (!_disposed) {
        _errorMessage = _userMessage(error);
        if (error is QuestApiError) {
          _fieldErrors = Map.unmodifiable(error.fields);
        }
      }
      return false;
    } finally {
      _endWrite();
    }
  }

  QuestRoute? routeById(String id) {
    if (_byId[id] case final known?) return known;
    for (final route in _routes) {
      if (route.id == id) return route;
    }
    return null;
  }

  bool _validDraft(RouteDraft draft) {
    final message = hardRouteDurationError(
      draft.difficulty,
      draft.estimatedMinutes,
    );
    if (message == null) return true;
    _errorMessage = message;
    _fieldErrors = {'estimated_minutes': message};
    _notifySafely();
    return false;
  }

  bool _beginWrite() {
    if (_disposed || _isSaving) return false;
    _isSaving = true;
    _lastSaved = null;
    _errorMessage = null;
    _fieldErrors = const {};
    _notifySafely();
    return true;
  }

  void _endWrite() {
    _isSaving = false;
    _notifySafely();
  }

  void _upsert(QuestRoute saved) {
    _byId[saved.id] = saved;
    if (usesServerSearch) return;
    final updated = <QuestRoute>[];
    var replaced = false;
    for (final route in _routes) {
      if (route.id == saved.id) {
        updated.add(saved);
        replaced = true;
      } else {
        updated.add(route);
      }
    }
    if (!replaced) updated.add(saved);
    _routes = List.unmodifiable(updated);
    _refreshDataState();
  }

  void _refreshDataState() {
    if (_status == CatalogStatus.loading || _status == CatalogStatus.error) {
      return;
    }
    _status = _routes.isEmpty ? CatalogStatus.empty : CatalogStatus.data;
  }

  String _userMessage(Object error) {
    if (error is StateError) return error.message;
    if (error is ArgumentError) {
      return error.message?.toString() ?? 'Некорректные данные маршрута';
    }
    return error.toString();
  }

  void _notifySafely() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
