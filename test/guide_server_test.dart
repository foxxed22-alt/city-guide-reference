import 'package:city_quest/runtime/guide_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Адрес сервера нормализуется, открытые и вложенные URL отклоняются', () {
    expect(
      parseGuideServer('  https://guide.example:8443/  ').origin,
      'https://guide.example:8443',
    );
    for (final url in [
      'http://guide.example',
      'https://',
      'https://name:secret@guide.example',
      'https://guide.example/api/v1',
      'https://guide.example?token=sample',
      'https://guide.example#session',
      'https://guide.example:99999',
    ]) {
      expect(() => parseGuideServer(url), throwsFormatException, reason: url);
    }
  });

  test('Снимки учитывают сервер и порт и имеют безопасное имя файла', () {
    final first = snapshotDatabaseName(
      parseGuideServer('https://guide.example'),
    );
    final second = snapshotDatabaseName(
      parseGuideServer('https://guide.example:8443'),
    );
    expect(first, matches(r'^guide-[a-f0-9]{64}\.db$'));
    expect(first, isNot(second));
    expect(
      first,
      snapshotDatabaseName(parseGuideServer('https://guide.example/')),
    );
  });
}
