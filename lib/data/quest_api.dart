import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

typedef Json = Map<String, Object?>;

Json jsonObject(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw const FormatException('Ожидался объект JSON.');
}

String jsonString(Json body, String key) {
  final value = body[key];
  if (value is String && value.trim().isNotEmpty) return value;
  throw FormatException('Некорректное поле $key.');
}

int jsonInt(Json body, String key) {
  final value = body[key];
  if (value is int) return value;
  throw FormatException('Некорректное поле $key.');
}

class QuestApiError implements Exception {
  const QuestApiError(
    this.message, {
    this.status,
    this.temporary = false,
    this.fields = const {},
  });
  final String message;
  final int? status;
  final bool temporary;
  final Map<String, String> fields;
  @override
  String toString() => message;
}

class QuestApi {
  QuestApi(
    this.base,
    this.client, {
    this.timeout = const Duration(seconds: 8),
  }) {
    if (!{'https', 'http'}.contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw ArgumentError('Укажите адрес API по HTTP или HTTPS.');
    }
  }

  final Uri base;
  final http.Client client;
  final Duration timeout;

  Future<Json> send(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Json? data,
    String? token,
    int expected = 200,
  }) async {
    final url = base.replace(
      pathSegments: ['api', 'v1', ...path],
      queryParameters: query,
    );
    final request = http.Request(method, url)
      ..followRedirects = false
      ..persistentConnection = !const {
        '127.0.0.1',
        'localhost',
        '::1',
      }.contains(base.host);
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (data != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(data);
    }
    late http.Response response;
    try {
      response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      throw const QuestApiError(
        'Сервер не ответил вовремя. Повторите запрос.',
        temporary: true,
      );
    } on http.ClientException {
      throw const QuestApiError(
        'Не удалось связаться с сервером.',
        temporary: true,
      );
    }
    final status = response.statusCode;
    if (status != expected) {
      throw QuestApiError(
        switch (status) {
          401 => 'Требуется вход в систему.',
          404 => 'Маршрут или точка не найдены.',
          409 => 'Состояние изменилось. Обновите карточку.',
          422 => 'Сервер отклонил введённые данные.',
          _ => 'Ошибка запроса ($status).',
        },
        status: status,
        temporary: const {502, 503, 504}.contains(status),
        fields: status == 422
            ? _validationFields(response.bodyBytes)
            : const {},
      );
    }
    if (expected == 204) return const {};
    try {
      return jsonObject(jsonDecode(utf8.decode(response.bodyBytes)));
    } on FormatException {
      throw const FormatException('Сервер вернул некорректный JSON.');
    }
  }

  Map<String, String> _validationFields(List<int> bytes) {
    try {
      final result = <String, String>{};
      final errors = jsonObject(jsonDecode(utf8.decode(bytes)))['detail'];
      if (errors is! List) return result;
      for (final item in errors.whereType<Json>()) {
        final location = item['loc'];
        final message = item['msg'];
        if (location is List &&
            location.length == 2 &&
            location.first == 'body' &&
            const {
              'title',
              'district',
              'difficulty',
              'estimated_minutes',
            }.contains(location.last) &&
            message is String) {
          result[location.last as String] = message;
        }
      }
      return result;
    } on FormatException {
      return const {};
    }
  }
}

class HttpQuestRoutes {
  HttpQuestRoutes(this.api, {this.getToken, this.onUnauthorized});

  final QuestApi api;
  final String? Function()? getToken;
  final void Function()? onUnauthorized;

  Future<Json> _send(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Json? data,
    int expected = 200,
  }) async {
    final token = getToken?.call();
    if (getToken != null && token == null) {
      throw const QuestApiError('Сначала подтвердите сессию.', status: 401);
    }
    try {
      final response = await api.send(
        method,
        ['routes', ...path],
        query: query,
        data: data,
        token: token,
        expected: expected,
      );
      if (token != null && getToken?.call() != token) {
        throw const QuestApiError('Сессия изменилась.', status: 401);
      }
      return response;
    } on QuestApiError catch (error) {
      if (error.status == 401 && token != null && getToken?.call() == token) {
        onUnauthorized?.call();
      }
      rethrow;
    }
  }

  Future<Json> page(
    String query,
    String? difficulty,
    int offset,
    int limit,
  ) async {
    final body = await _send(
      'GET',
      [],
      query: {
        'q': query,
        'difficulty': ?difficulty,
        'offset': '$offset',
        'limit': '$limit',
        'search_in': 'title_or_district',
      },
    );
    final next = body['next_offset'];
    if (!body.containsKey('next_offset') ||
        body['items'] is! List ||
        (next != null && (next is! int || next <= offset))) {
      throw const FormatException('Некорректная страница каталога.');
    }
    return body;
  }

  Future<Json> get(String id) => _send('GET', [id]);
  Future<Json> create(Json draft) =>
      _send('POST', [], data: draft, expected: 201);
  Future<Json> update(String id, Json changes) =>
      _send('PATCH', [id], data: changes);
  Future<void> delete(String id) async {
    await _send('DELETE', [id], expected: 204);
  }

  Future<Json> progress(String id) => _send('GET', [id, 'progress']);
  Future<Json> mark(String id, String point) =>
      _send('PUT', [id, 'progress', point]);
  Future<Json> map(String id) => _send('GET', [id, 'map']);
  Future<Json> snapshot(String id) => _send('GET', [id, 'snapshot']);
}
