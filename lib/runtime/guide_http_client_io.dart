import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'guide_server.dart';

http.Client guideHttpClient(Uri endpoint) {
  const trusted = String.fromEnvironment('QUEST_TEST_CA_PEM_BASE64');
  if (trusted.isEmpty || endpoint != parseGuideServer(guideDefaultServer)) {
    return http.Client();
  }
  final context = SecurityContext(withTrustedRoots: true)
    ..setTrustedCertificatesBytes(base64Decode(trusted));
  return IOClient(HttpClient(context: context));
}
