import 'package:flutter/material.dart';

import '../data/quest_api.dart';
import '../optional/route_share.dart';
import '../data/quest_snapshots.dart';
import '../session/quest_session.dart';

class QuestLoginScreen extends StatefulWidget {
  const QuestLoginScreen({
    super.key,
    required this.session,
    this.onConfigureServer,
  });
  final QuestSession session;
  final VoidCallback? onConfigureServer;

  @override
  State<QuestLoginScreen> createState() => _QuestLoginScreenState();
}

class _QuestLoginScreenState extends State<QuestLoginScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _password = TextEditingController();

  void _submit() {
    if (widget.session.busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    widget.session.login(_name.text, _password.text);
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Городской гид')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: AutofillGroup(
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.explore_outlined,
                      size: 44,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Вход',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: 'Имя пользователя',
                      ),
                      autofillHints: const [AutofillHints.username],
                      textInputAction: TextInputAction.next,
                      validator: (text) => text == null || text.trim().isEmpty
                          ? 'Введите имя.'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      decoration: const InputDecoration(labelText: 'Пароль'),
                      obscureText: true,
                      validator: (text) => text == null || text.isEmpty
                          ? 'Введите пароль.'
                          : null,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                    if (widget.session.error case final error?)
                      _ErrorMessage(error.toString()),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: widget.session.busy ? null : _submit,
                      child: const Text('Войти'),
                    ),
                    if (widget.session.busy)
                      const LinearProgressIndicator(semanticsLabel: 'Вход'),
                    if (widget.onConfigureServer != null)
                      TextButton(
                        onPressed: widget.session.busy
                            ? null
                            : widget.onConfigureServer,
                        child: const Text('Адрес сервера'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class QuestSessionCheckScreen extends StatelessWidget {
  const QuestSessionCheckScreen({
    super.key,
    required this.session,
    this.onConfigureServer,
  });
  final QuestSession session;
  final VoidCallback? onConfigureServer;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Городской гид')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Проверка сессии',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 20),
              if (session.status == SessionStatus.unavailable) ...[
                _ErrorMessage(
                  session.error?.toString() ?? 'Проверка временно недоступна.',
                ),
                FilledButton(
                  onPressed: session.restore,
                  child: const Text('Повторить'),
                ),
                TextButton(
                  onPressed: session.invalidate,
                  child: const Text('Войти заново'),
                ),
                if (onConfigureServer != null)
                  TextButton(
                    onPressed: onConfigureServer,
                    child: const Text('Адрес сервера'),
                  ),
              ] else
                const CircularProgressIndicator(
                  semanticsLabel: 'Проверка сессии',
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class QuestPrivateRouteScreen extends StatefulWidget {
  const QuestPrivateRouteScreen({
    super.key,
    required this.id,
    required this.session,
    required this.snapshots,
    this.actions,
    this.editRoute,
    this.extraContent,
  });
  final String id;
  final QuestSession session;
  final SnapshotRepository snapshots;
  final List<Widget> Function(BuildContext, RouteSnapshot)? actions;
  final Future<void> Function(BuildContext)? editRoute;
  final List<Widget> Function(BuildContext, RouteSnapshot)? extraContent;

  @override
  State<QuestPrivateRouteScreen> createState() =>
      _QuestPrivateRouteScreenState();
}

class _QuestPrivateRouteScreenState extends State<QuestPrivateRouteScreen> {
  RouteSnapshot? _snapshot;
  Object? _error;
  bool _busy = false;
  bool _allowed = false;
  int _loadId = 0;
  int? _loadedSession;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_sessionChanged);
    _load();
  }

  @override
  void didUpdateWidget(QuestPrivateRouteScreen old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) {
      old.session.removeListener(_sessionChanged);
      widget.session.addListener(_sessionChanged);
    }
    if (old.id != widget.id || old.session != widget.session) {
      ++_loadId;
      _snapshot = null;
      _busy = false;
      _allowed = false;
      _load();
    }
  }

  void _sessionChanged() {
    if (widget.session.active != null &&
        widget.session.revision == _loadedSession) {
      return;
    }
    ++_loadId;
    setState(() {
      _busy = false;
      _snapshot = null;
      _allowed = false;
      _error = null;
    });
  }

  Future<void> _load({bool mark = false}) async {
    if (_busy || widget.session.active == null || (mark && !_allowed)) return;
    final id = ++_loadId;
    final epoch = widget.session.revision;
    _loadedSession = epoch;
    final previous = _snapshot;
    setState(() {
      _busy = true;
      _allowed = false;
      _error = null;
    });
    try {
      final result = mark
          ? await widget.snapshots.mark(previous!)
          : await widget.snapshots.load(widget.id);
      if (!mounted || id != _loadId || epoch != widget.session.revision) return;
      setState(() {
        _snapshot = result;
        _allowed = !result.isCached && result.nextId != null;
      });
    } on StaleSnapshot {
      // Navigation or a session change superseded this operation.
    } catch (error) {
      if (!mounted || id != _loadId || epoch != widget.session.revision) return;
      setState(() {
        _snapshot = null;
        _error = error;
      });
    } finally {
      if (mounted && id == _loadId) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_sessionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.session.active == null ? null : _snapshot;
    final seen = snapshot?.progress['completed_checkpoint_ids'];
    final count = seen is List
        ? seen.length
        : snapshot?.progress['completed_count'] ?? 0;
    final next = snapshot?.checkpoints
        .where((point) => point['id'] == snapshot.nextId)
        .firstOrNull;
    final locale = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final completed = seen is List ? seen.toSet() : <String>{};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Маршрут'),
        actions: [
          if (snapshot != null) ...?widget.actions?.call(context, snapshot),
          if (snapshot != null && widget.editRoute != null)
            IconButton(
              tooltip: 'Редактировать',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _busy || snapshot.isCached
                  ? null
                  : () async {
                      await widget.editRoute!(context);
                      if (mounted) await _load();
                    },
            ),
          IconButton(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
            tooltip: 'Обновить',
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_busy)
              const LinearProgressIndicator(
                semanticsLabel: 'Загрузка маршрута',
              ),
            if (_error case final error?) ...[
              _ErrorMessage(error.toString()),
              OutlinedButton(
                onPressed: _busy ? null : _load,
                child: const Text('Повторить'),
              ),
            ],
            if (snapshot != null) ...[
              Text(
                jsonString(snapshot.route, 'title'),
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                jsonString(snapshot.route, 'district'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(switch (snapshot.route['estimated_minutes']) {
                final int minutes => 'Около $minutes мин',
                _ => 'Время прохождения пока неизвестно',
              }),
              if (snapshot.isCached)
                Card(
                  margin: const EdgeInsets.only(top: 16),
                  color: theme.colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        'Сохранено ${locale.formatCompactDate(snapshot.receivedAt.toLocal())}, '
                        '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(snapshot.receivedAt.toLocal()), alwaysUse24HourFormat: true)}',
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(
                  'Прогресс: $count из ${snapshot.checkpoints.length}',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (snapshot.checkpoints.isNotEmpty) ...[
                const SizedBox(height: 10),
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: completed.length / snapshot.checkpoints.length,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 12),
                for (final (index, point) in snapshot.checkpoints.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: completed.contains(point['id'])
                        ? const Icon(
                            Icons.check_circle_outline,
                            semanticLabel: 'Пройдена',
                          )
                        : CircleAvatar(radius: 14, child: Text('${index + 1}')),
                    title: Text(jsonString(point, 'title')),
                    subtitle: point['id'] == snapshot.nextId
                        ? Text(point['hint']! as String)
                        : null,
                  ),
              ],
              if (next != null) ...[
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: _busy || !_allowed
                      ? null
                      : () => _load(mark: true),
                  child: const Text('Отметить следующую точку'),
                ),
              ] else if (snapshot.checkpoints.isNotEmpty)
                const Text('Маршрут пройден')
              else
                const Text('Контрольных точек пока нет'),
              const SizedBox(height: 16),
              RouteShareButton(
                routeId: widget.id,
                title: jsonString(snapshot.route, 'title'),
                district: jsonString(snapshot.route, 'district'),
              ),
              ...?widget.extraContent?.call(context, snapshot),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorMessage extends StatelessWidget {
  const _ErrorMessage(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 12),
      child: Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );
}
