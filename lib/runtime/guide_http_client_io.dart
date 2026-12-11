import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'guide_server.dart';

http.Client guideHttpClient(Uri endpoint) {
  const trusted = String.fromEnvironment('QUEST_TEST_CA_PEM_BASE64');
  final useTestCa =
      trusted.isNotEmpty && endpoint == parseGuideServer(guideDefaultServer);
  final context = useTestCa
      ? (SecurityContext(withTrustedRoots: true)
          ..setTrustedCertificatesBytes(base64Decode(trusted)))
      : null;
  return _GuideIOClient(HttpClient(context: context));
}

class _GuideIOClient extends IOClient {
  _GuideIOClient(super.inner);

  @override
  Future<IOStreamedResponse> send(http.BaseRequest request) async {
    try {
      return await super.send(request);
    } on HandshakeException catch (error) {
      // Dart reports an EOF before it receives a server certificate this way.
      // Certificate validation errors carry a different message and must fail.
      if (error.osError == null &&
          error.message == 'Connection terminated during handshake') {
        throw http.ClientException(error.message, request.url);
      }
      rethrow;
    }
  }
}
