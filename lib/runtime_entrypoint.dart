import 'package:flutter/material.dart';

import 'runtime/quest_app.dart';
import 'runtime/quest_runtime.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    runApp(QuestApp(runtime: await QuestRuntime.open()));
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('Городской квест')),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Не удалось запустить приложение.\n$error'),
            ),
          ),
        ),
      ),
    );
  }
}
