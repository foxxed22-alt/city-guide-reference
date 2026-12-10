import 'package:flutter/material.dart';

import '../models/quest_route.dart';
import 'route_labels.dart';

class RouteDetailsBody extends StatelessWidget {
  const RouteDetailsBody({
    super.key,
    required this.route,
    this.actions = const [],
  });

  final QuestRoute route;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.location_city_outlined,
              color: theme.colorScheme.primary,
              size: 32,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                route.title,
                style: theme.textTheme.headlineSmall,
                softWrap: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        _DetailRow(label: 'ID', value: route.id),
        _DetailRow(label: 'Район', value: route.district),
        _DetailRow(
          label: 'Сложность',
          value: difficultyLabel(route.difficulty),
        ),
        _DetailRow(
          label: 'Длительность',
          value: formatDuration(route.estimatedMinutes),
        ),
        ...actions,
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          Text(value, style: theme.textTheme.bodyLarge, softWrap: true),
        ],
      ),
    );
  }
}
