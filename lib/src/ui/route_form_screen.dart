import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../catalog/catalog_view_model.dart';
import '../models/quest_route.dart';
import '../models/quest_rules.dart';
import '../models/route_draft.dart';
import 'not_found_screen.dart';
import 'route_labels.dart';

class RouteFormScreen extends StatefulWidget {
  const RouteFormScreen.create({super.key}) : routeId = null;

  const RouteFormScreen.edit({super.key, required this.routeId});

  final String? routeId;

  bool get isEditing => routeId != null;

  @override
  State<RouteFormScreen> createState() => _RouteFormScreenState();
}

class _RouteFormScreenState extends State<RouteFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _districtController;
  late final TextEditingController _minutesController;

  Difficulty _difficulty = Difficulty.easy;
  QuestRoute? _originalRoute;
  bool _populated = false;
  bool _submitted = false;
  bool _submitting = false;
  Future<QuestRoute?>? _loading;
  Map<String, String> _serverErrors = {};
  String? _summaryError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final model = context.read<CatalogViewModel>();
    if (widget.isEditing && model.usesServerSearch) {
      _loading ??= Future.microtask(() => model.fetchRoute(widget.routeId!));
    }
  }

  void _editField(String field) {
    setState(() {
      _serverErrors.remove(field);
      _summaryError = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _districtController = TextEditingController();
    _minutesController = TextEditingController();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _districtController.dispose();
    _minutesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<CatalogViewModel>();
    final loading = _loading;
    if (loading != null) {
      return FutureBuilder<QuestRoute?>(
        future: loading,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Scaffold(
              appBar: AppBar(title: const Text('Редактировать маршрут')),
              body: const Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.hasError) {
            return Scaffold(
              appBar: AppBar(title: const Text('Редактировать маршрут')),
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(snapshot.error.toString()),
                    FilledButton(
                      onPressed: () => setState(() {
                        _loading = Future.microtask(
                          () => viewModel.fetchRoute(widget.routeId!),
                        );
                      }),
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ),
            );
          }
          final route = snapshot.data;
          if (route == null) return NotFoundScreen(routeId: widget.routeId);
          if (!_populated) _populate(route);
          return _form(viewModel);
        },
      );
    }

    if (widget.isEditing) {
      if (viewModel.status == CatalogStatus.initial ||
          viewModel.status == CatalogStatus.loading) {
        return Scaffold(
          appBar: AppBar(title: const Text('Редактировать маршрут')),
          body: const Center(child: CircularProgressIndicator()),
        );
      }
      final route = viewModel.routeById(widget.routeId!);
      if (route == null) return NotFoundScreen(routeId: widget.routeId);
      if (!_populated) {
        _populate(route);
      }
    }

    return _form(viewModel);
  }

  Widget _form(CatalogViewModel viewModel) {
    final title = widget.isEditing
        ? 'Редактировать маршрут'
        : 'Добавить маршрут';
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return PopScope(
      canPop: _submitted || !_isDirty(),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _requestExit();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 32 + bottomInset),
              children: [
                TextFormField(
                  controller: _titleController,
                  key: const ValueKey('route-title'),
                  readOnly: _submitting,
                  forceErrorText: _serverErrors['title'],
                  onChanged: (_) => _editField('title'),
                  decoration: const InputDecoration(
                    labelText: 'Название',
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.next,
                  validator: _validateTitle,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _districtController,
                  key: const ValueKey('route-district'),
                  readOnly: _submitting,
                  forceErrorText: _serverErrors['district'],
                  onChanged: (_) => _editField('district'),
                  decoration: const InputDecoration(
                    labelText: 'Район',
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.next,
                  validator: _validateDistrict,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<Difficulty>(
                  initialValue: _difficulty,
                  forceErrorText: _serverErrors['difficulty'],
                  decoration: const InputDecoration(
                    labelText: 'Сложность',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final difficulty in Difficulty.values)
                      DropdownMenuItem(
                        value: difficulty,
                        child: Text(difficultyLabel(difficulty)),
                      ),
                  ],
                  onChanged: viewModel.isSaving
                      ? null
                      : (value) {
                          if (value != null) {
                            _difficulty = value;
                            _editField('difficulty');
                            _editField('estimated_minutes');
                          }
                        },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _minutesController,
                  key: const ValueKey('route-estimated_minutes'),
                  readOnly: _submitting,
                  forceErrorText: _serverErrors['estimated_minutes'],
                  onChanged: (_) => _editField('estimated_minutes'),
                  decoration: const InputDecoration(
                    labelText: 'Длительность, минуты',
                    helperText: 'Оставьте пустым, если время неизвестно',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  validator: _validateMinutes,
                ),
                if (_summaryError case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('route-save'),
                      onPressed: viewModel.isSaving ? null : _save,
                      icon: viewModel.isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: const Text('Сохранить'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: viewModel.isSaving ? null : _requestExit,
                      child: const Text('Отмена'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _populate(QuestRoute route) {
    _originalRoute = route;
    _titleController.text = route.title;
    _districtController.text = route.district;
    _minutesController.text = route.estimatedMinutes?.toString() ?? '';
    _difficulty = route.difficulty;
    _populated = true;
  }

  String? _validateTitle(String? value) {
    final length = (value ?? '').trim().runes.length;
    if (length < 1) return 'Введите название';
    if (length > 120) return 'Название должно быть не длиннее 120 символов';
    return null;
  }

  String? _validateDistrict(String? value) {
    final length = (value ?? '').trim().runes.length;
    if (length < 1) return 'Введите район';
    if (length > 80) return 'Район должен быть не длиннее 80 символов';
    return null;
  }

  String? _validateMinutes(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return hardRouteDurationError(_difficulty, null);
    final minutes = RegExp(r'^[0-9]+$').hasMatch(text)
        ? int.tryParse(text)
        : null;
    if (minutes == null || minutes < 1) return 'Введите целое число больше 0';
    return hardRouteDurationError(_difficulty, minutes);
  }

  int? get _minutesFromField {
    final text = _minutesController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  RouteDraft _draftFromFields() => RouteDraft(
    title: _titleController.text.trim(),
    district: _districtController.text.trim(),
    difficulty: _difficulty,
    estimatedMinutes: _minutesFromField,
  );

  bool _isDirty() {
    final original = _originalRoute;
    if (!widget.isEditing || original == null) {
      return _titleController.text.trim().isNotEmpty ||
          _districtController.text.trim().isNotEmpty ||
          _minutesController.text.trim().isNotEmpty ||
          _difficulty != Difficulty.easy;
    }
    return _titleController.text.trim() != original.title ||
        _districtController.text.trim() != original.district ||
        _minutesFromField != original.estimatedMinutes ||
        _difficulty != original.difficulty;
  }

  Future<void> _save() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    final viewModel = context.read<CatalogViewModel>();
    final draft = _draftFromFields();
    setState(() {
      _submitting = true;
      _summaryError = null;
    });
    final success = widget.isEditing
        ? await viewModel.updateRoute(widget.routeId!, draft)
        : await viewModel.createRoute(draft);
    if (!mounted) return;
    if (success) {
      setState(() {
        _submitting = false;
        _submitted = true;
      });
      final created = viewModel.lastSaved;
      if (!widget.isEditing && viewModel.usesServerSearch && created != null) {
        context.goNamed(
          'route-details',
          pathParameters: {'routeId': created.id},
        );
      } else {
        Navigator.of(context).pop(true);
      }
    } else {
      setState(() {
        _submitting = false;
        _serverErrors = Map.of(viewModel.fieldErrors);
        _summaryError = _serverErrors.isEmpty
            ? viewModel.errorMessage ?? 'Не удалось сохранить маршрут'
            : 'Проверьте выделенные поля.';
      });
    }
  }

  Future<void> _requestExit() async {
    if (!_isDirty()) {
      setState(() => _submitted = true);
      Navigator.of(context).pop();
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Выйти без сохранения?'),
        content: const Text('Изменения черновика будут потеряны.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Остаться'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      setState(() => _submitted = true);
      Navigator.of(context).pop();
    }
  }
}
