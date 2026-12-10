import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class NotFoundScreen extends StatelessWidget {
  const NotFoundScreen({super.key, this.path, this.routeId});

  final String? path;
  final String? routeId;

  @override
  Widget build(BuildContext context) {
    final message = routeId != null
        ? 'Маршрут не найден'
        : 'Страница не найдена';
    final detail = routeId != null
        ? 'В каталоге нет записи с ID $routeId.'
        : 'Адрес ${path ?? 'неизвестен'} не совпадает с маршрутами приложения.';
    return Scaffold(
      appBar: AppBar(title: Text(message)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.search_off_outlined, size: 48),
              const SizedBox(height: 16),
              Text(message, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(detail, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => context.go('/'),
                child: const Text('В каталог'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
