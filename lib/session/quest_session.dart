import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/quest_api.dart';

abstract interface class SessionStorage {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> clear();
}

class SecureSessionStorage implements SessionStorage {
  SecureSessionStorage(this.origin, {FlutterSecureStorage? store})
    : _store = store ?? const FlutterSecureStorage();
  final String origin;
  final FlutterSecureStorage _store;
  String get _key => 'city_quest.session.$origin';

  @override
  Future<String?> read() => _store.read(key: _key);
  @override
  Future<void> write(String token) => _store.write(key: _key, value: token);
  @override
  Future<void> clear() => _store.delete(key: _key);
}

enum SessionStatus { checking, guest, active, unavailable }

class ConfirmedSession {
  const ConfirmedSession(this.userId, this.token, this.expiresAt);
  final String userId;
  final String token;
  final DateTime expiresAt;
}

class QuestSession extends ChangeNotifier {
  QuestSession(
    this.api,
    this.storage, {
    this.clearSnapshots,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (api.base.scheme != 'https') {
      throw ArgumentError('Для защищённого режима требуется HTTPS.');
    }
  }

  final QuestApi api;
  final SessionStorage storage;
  final Future<void> Function(String user)? clearSnapshots;
  final DateTime Function() _clock;
  Timer? _timer;
  bool _closed = false;
  Future<void> _storageChanges = Future<void>.value();
  SessionStatus _status = SessionStatus.checking;
  ConfirmedSession? _session;
  bool _busy = false;
  int _revision = 0;
  Object? _error;

  SessionStatus get status => _status;
  bool get busy => _busy;
  Object? get error => _error;
  int get revision => _revision;
  ConfirmedSession? get active {
    final session = _session;
    return session != null && _clock().isBefore(session.expiresAt)
        ? session
        : null;
  }

  bool _current(int revision) => !_closed && revision == _revision;

  Future<void> _mutateStorage(Future<void> Function() action) {
    final result = _storageChanges.then((_) => action());
    _storageChanges = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> restore() async {
    if (_busy || active != null || _closed) return;
    final run = ++_revision;
    _status = SessionStatus.checking;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await _storageChanges;
      final token = await storage.read();
      if (!_current(run)) return;
      if (token == null || token.isEmpty) {
        _status = SessionStatus.guest;
        return;
      }
      final data = await api.send('GET', ['session'], token: token);
      if (_current(run)) _approve(data, token);
    } on QuestApiError catch (error) {
      if (!_current(run)) return;
      if (error.status == 401) {
        await invalidate();
      } else {
        _error = error;
        _status = SessionStatus.unavailable;
      }
    } catch (error) {
      if (_current(run)) {
        _error = error;
        _status = SessionStatus.unavailable;
      }
    } finally {
      if (_current(run)) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> login(String name, String password) async {
    if (_busy || _closed || _status != SessionStatus.guest) return;
    final run = ++_revision;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final result = await api.send(
        'POST',
        ['session'],
        data: {'username': name.trim(), 'password': password},
      );
      final token = jsonString(result, 'access_token');
      final session = _parse(result, token);
      if (!_current(run)) return;
      await _mutateStorage(() async {
        if (_current(run)) await storage.write(token);
      });
      if (_current(run)) _setActive(session);
    } catch (error) {
      if (_current(run)) {
        _error = error is QuestApiError && error.status == 401
            ? const QuestApiError('Проверьте имя и пароль.', status: 401)
            : error;
      }
    } finally {
      if (_current(run)) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  ConfirmedSession _parse(Json data, String token) {
    final seconds = jsonInt(data, 'expires_in');
    if (seconds <= 0) throw const FormatException('Срок сессии истёк.');
    return ConfirmedSession(
      jsonString(data, 'user_id'),
      token,
      _clock().add(Duration(seconds: seconds)),
    );
  }

  void _approve(Json data, String token) => _setActive(_parse(data, token));

  void _setActive(ConfirmedSession session) {
    _timer?.cancel();
    _session = session;
    _status = SessionStatus.active;
    _timer = Timer(
      session.expiresAt.difference(_clock()),
      () => unawaited(invalidate()),
    );
  }

  Future<void> invalidate() => _endSession(revoke: false);
  Future<void> logout() => _endSession(revoke: true);

  Future<void> _endSession({required bool revoke}) async {
    if (_closed) return;
    final old = _session;
    final run = ++_revision;
    _timer?.cancel();
    _session = null;
    _status = SessionStatus.guest;
    _busy = false;
    _error = null;
    final clearing = _mutateStorage(() async {
      await storage.clear();
      if (old != null) await clearSnapshots?.call(old.userId);
    });
    notifyListeners();
    if (revoke && old != null) {
      // The private view has already closed. Revocation is best effort during a network failure.
      unawaited(
        api
            .send('DELETE', ['session'], token: old.token, expected: 204)
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
    try {
      await clearing;
    } catch (error) {
      if (_current(run)) {
        _error = error;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }
}
