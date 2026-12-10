import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../runtime/catalog_preferences.dart';
import '../../runtime/quest_runtime.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<CatalogPreferences?>();
    final session = context.read<QuestRuntime?>()?.session;
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        children: [
          if (preferences != null)
            SwitchListTile(
              title: const Text('Сортировать по названию'),
              subtitle: const Text(
                'Для одинаковых названий используется ID маршрута',
              ),
              value: preferences.sortByTitle,
              onChanged: preferences.busy
                  ? null
                  : (value) async {
                      try {
                        await preferences.setSortByTitle(value);
                      } catch (_) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Не удалось сохранить настройку.'),
                          ),
                        );
                      }
                    },
            ),
          if (session?.active case final current?)
            ListTile(
              title: const Text('Выйти из аккаунта'),
              subtitle: Text(current.userId),
              leading: const Icon(Icons.logout),
              onTap: session!.logout,
            ),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Городской квест'),
            subtitle: Text('Учебный каталог маршрутов Q01'),
          ),
          ListTile(
            leading: const Icon(Icons.route_outlined),
            title: const Text('Открыть Секреты старого рынка'),
            subtitle: const Text('Учебная ссылка по ID market-secrets'),
            onTap: () => context.pushNamed(
              'route-details',
              pathParameters: {'routeId': 'market-secrets'},
            ),
          ),
          ListTile(
            leading: const Icon(Icons.signpost_outlined),
            title: const Text('Открыть Знаки тихих дворов'),
            onTap: () => context.pushNamed(
              'route-details',
              pathParameters: {'routeId': 'courtyard-signs'},
            ),
          ),
        ],
      ),
    );
  }
}
