import 'package:flutter/material.dart';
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
        ],
      ),
    );
  }
}
