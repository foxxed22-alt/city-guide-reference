import 'package:flutter/material.dart';

import '../models/quest_route.dart';
import 'route_labels.dart';

class RouteCard extends StatelessWidget {
  const RouteCard({super.key, required this.route, required this.onOpen});

  final QuestRoute route;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.route_outlined, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      route.title,
                      style: theme.textTheme.titleMedium,
                      softWrap: true,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      route.district,
                      style: theme.textTheme.bodyMedium,
                      softWrap: true,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${formatDuration(route.estimatedMinutes)}\nСложность: ${difficultyLabel(route.difficulty)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
