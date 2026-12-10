import 'dart:io';

import 'package:city_quest/src/catalog/catalog_file.dart';
import 'package:city_quest/src/catalog/route_queries.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln('Использование: dart tool/inspect_catalog.dart <файл>');
    exitCode = 1;
    return;
  }

  final path = arguments.single;
  try {
    final catalog = await loadCatalog(File(path));
    final shortRoutes = selectShortRoutes(catalog, maxMinutes: 30);
    stdout.writeln('Прочитано: ${catalog.length}');
    final ids = shortRoutes.map((route) => route.id).join(', ');
    stdout.writeln('До 30 минут: ${ids.isEmpty ? 'нет маршрутов' : ids}');
  } on FormatException catch (error) {
    stderr.writeln('Ошибка формата $path: ${error.message}');
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln('Не удалось прочитать $path: ${error.message}');
    exitCode = 1;
  }
}
