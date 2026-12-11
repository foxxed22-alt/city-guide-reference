import 'dart:convert';

import 'package:crypto/crypto.dart';

const guideServerPreference = 'guide.serverOrigin';
const guideDefaultServer = String.fromEnvironment('QUEST_API_BASE');

Uri parseGuideServer(String address) {
  final uri = Uri.tryParse(address.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      uri.port <= 0 ||
      uri.port > 65535 ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw const FormatException('Введите HTTPS-адрес сервера без пути.');
  }
  return Uri.parse(uri.origin);
}

String snapshotDatabaseName(Uri endpoint) =>
    'guide-${sha256.convert(utf8.encode(endpoint.origin))}.db';
