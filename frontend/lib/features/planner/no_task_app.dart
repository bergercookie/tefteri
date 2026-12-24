/// Tells a user who has connected no task app what to do.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../theme/theme.dart';
import '../settings/sync_controller.dart' show connectionsProvider;

/// True when the connections are known and none of them holds tasks.
bool noTaskApp(WidgetRef ref) {
  final connections = ref.watch(connectionsProvider).valueOrNull;
  return connections != null && !connections.any((c) => c.kind == 'tasks');
}

/// Says that there is no task app, with the way to the screen that adds one.
class NoTaskApp extends StatelessWidget {
  /// Creates the state.
  const NoTaskApp({super.key});

  @override
  Widget build(BuildContext context) => EmptyState(
        messageKey: const Key('no-task-app'),
        icon: Icons.link_off_outlined,
        message: 'No task app is connected.',
        action: FilledButton(
          key: const Key('no-task-app-connect'),
          onPressed: () =>
              GoRouter.maybeOf(context)?.go('/settings/connections'),
          child: const Text('Connect an app'),
        ),
      );
}
