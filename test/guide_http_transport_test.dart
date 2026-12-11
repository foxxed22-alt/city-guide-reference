import 'dart:io';

import 'package:city_quest/data/quest_api.dart';
import 'package:city_quest/runtime/guide_http_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Разрыв TLS до сертификата считается временной сетевой ошибкой',
    () async {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(listener.close);
      final connections = listener.listen((socket) async {
        await socket.first;
        await socket.close();
        socket.destroy();
      });
      addTearDown(connections.cancel);
      final endpoint = Uri.parse('https://127.0.0.1:${listener.port}');
      final client = guideHttpClient(endpoint);
      addTearDown(client.close);
      await expectLater(
        QuestApi(endpoint, client).send('GET', ['routes']),
        throwsA(
          isA<QuestApiError>()
              .having((error) => error.temporary, 'temporary', isTrue)
              .having((error) => error.status, 'HTTP status', isNull),
        ),
      );
    },
  );
}
