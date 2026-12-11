import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'runtime/guide_server.dart';
import 'runtime/quest_app.dart';
import 'runtime/quest_runtime.dart';
import 'src/app/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GuideLauncher());
}

class GuideLauncher extends StatefulWidget {
  const GuideLauncher({super.key});

  @override
  State<GuideLauncher> createState() => _GuideLauncherState();
}

class _GuideLauncherState extends State<GuideLauncher> {
  final _preferences = SharedPreferencesAsync();
  final _address = TextEditingController();
  QuestRuntime? _runtime;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final saved = await _preferences.getString(guideServerPreference);
      if (!mounted) return;
      _address.text = saved ?? guideDefaultServer;
      if (_address.text.isNotEmpty) {
        final runtime = await QuestRuntime.open(
          serverAddress: parseGuideServer(_address.text),
        );
        if (!mounted) {
          runtime.dispose();
          return;
        }
        _runtime = runtime;
      }
    } catch (error) {
      _error = _message(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object error) => error is FormatException
      ? error.message
      : 'Не удалось подготовить приложение. Проверьте адрес и повторите.';

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    QuestRuntime? next;
    try {
      final endpoint = parseGuideServer(_address.text);
      next = await QuestRuntime.open(serverAddress: endpoint);
      await _preferences.setString(guideServerPreference, endpoint.origin);
      if (!mounted) return;
      _address.text = endpoint.origin;
      _runtime = next;
      next = null;
    } catch (error) {
      _error = _message(error);
    } finally {
      next?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_runtime case final runtime?) {
      return QuestApp(
        key: ObjectKey(runtime),
        runtime: runtime,
        onConfigureServer: () => setState(() => _runtime = null),
      );
    }
    return MaterialApp(
      title: 'Городской гид',
      debugShowCheckedModeBanner: false,
      theme: buildQuestTheme(Brightness.light),
      darkTheme: buildQuestTheme(Brightness.dark),
      home: Scaffold(
        appBar: AppBar(title: const Text('Городской гид')),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.explore_outlined, size: 44),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _address,
                      enabled: !_busy,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      decoration: InputDecoration(
                        labelText: 'Адрес сервера',
                        hintText: 'https://guide.example.org',
                        errorText: _error,
                        errorMaxLines: 3,
                      ),
                      onSubmitted: (_) => _connect(),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy ? null : _connect,
                      child: const Text('Продолжить'),
                    ),
                    if (_busy) const LinearProgressIndicator(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
