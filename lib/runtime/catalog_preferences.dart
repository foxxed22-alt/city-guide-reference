import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CatalogPreferences extends ChangeNotifier {
  CatalogPreferences(this.storage, bool sortByTitle)
    : _sortByTitle = sortByTitle;

  static const sortKey = 'catalog.sortByTitle';
  final SharedPreferencesAsync storage;
  bool _sortByTitle;
  bool _busy = false;
  bool _disposed = false;

  bool get sortByTitle => _sortByTitle;
  bool get busy => _busy;

  static Future<CatalogPreferences> load() async {
    final storage = SharedPreferencesAsync();
    return CatalogPreferences(storage, await storage.getBool(sortKey) ?? false);
  }

  Future<void> setSortByTitle(bool value) async {
    if (_busy || value == _sortByTitle) return;
    _busy = true;
    notifyListeners();
    try {
      await storage.setBool(sortKey, value);
      _sortByTitle = value;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
