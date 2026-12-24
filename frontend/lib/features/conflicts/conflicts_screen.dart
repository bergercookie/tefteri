/// Conflict resolution: shows both versions and lets the user pick one.
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/planning_api.dart';
import '../../core/planning_models.dart';
import '../../core/shell.dart';
import '../../theme/theme.dart';
import '../planner/planner_providers.dart';
import '../settings/sync_controller.dart';

/// Loads open conflicts (`GET /conflicts`). Read again after a sync and after
/// the server refused a change.
final conflictsProvider = FutureProvider.autoDispose<List<SyncConflict>>((ref) {
  ref.watch(conflictSignalProvider);
  ref.watch(syncControllerProvider.select((s) => s.lastSyncAt));
  return ref.watch(planningApiProvider).conflicts();
});

const _fieldNames = {
  'title': 'Title',
  'description': 'Description',
  'status': 'Status',
  'due_at': 'Due',
  'start': 'Start',
  'end': 'End',
  'location': 'Location',
};

const _timeFields = {'due_at', 'start', 'end'};

/// A value of a conflict as a person reads it: times in the local time.
String conflictValue(String field, Object? value) {
  if (value == null || value == '') return '-';
  if (field == 'status') return value == 'done' ? 'Done' : 'Open';
  final at = _timeFields.contains(field) ? DateTime.tryParse('$value') : null;
  if (at == null) return '$value';
  final t = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final day = '${t.year}-${two(t.month)}-${two(t.day)}';
  return '$day ${two(t.hour)}:${two(t.minute)}';
}

/// Lists conflicts with the local and remote version side by side.
class ConflictsScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const ConflictsScreen({super.key});

  @override
  ConsumerState<ConflictsScreen> createState() => _ConflictsScreenState();
}

class _ConflictsScreenState extends ConsumerState<ConflictsScreen> {
  String? _error;

  /// The conflicts that are being resolved: their buttons wait.
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    // The menu may hold an older list: read it again.
    Future.microtask(() {
      if (mounted && ref.read(conflictsProvider).hasValue) {
        ref.invalidate(conflictsProvider);
      }
    });
  }

  Future<void> _resolve(SyncConflict c, {required bool keepLocal}) async {
    if (!_busy.add(c.id)) return;
    setState(() {});
    String? problem;
    try {
      await ref
          .read(planningApiProvider)
          .resolveConflict(c.id, keepLocal: keepLocal);
    } on DioException catch (e) {
      problem = apiErrorMessage(e);
    }
    if (!mounted) return;
    setState(() {
      _busy.remove(c.id);
      _error = problem;
    });
    // Also after a failure: the server closes a conflict whose item is gone.
    ref.invalidate(conflictsProvider);
    ref.invalidate(plannerTasksProvider);
  }

  @override
  Widget build(BuildContext context) {
    final conflicts = ref.watch(conflictsProvider);
    return AppShell(
      title: 'Conflicts',
      body: Column(
        children: [
          if (_error != null)
            ErrorBanner(
                message: _error!,
                onDismiss: () => setState(() => _error = null)),
          Expanded(
            child: conflicts.when(
              loading: () => const Loading(),
              error: (e, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(apiErrorMessage(e), key: const Key('load-error')),
                    TextButton(
                      key: const Key('reload-button'),
                      onPressed: () => ref.invalidate(conflictsProvider),
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
              data: (list) => list.isEmpty
                  ? const EmptyState(
                      icon: Icons.call_split_outlined, message: 'No conflicts.')
                  : ListView(
                      padding: const EdgeInsets.all(8),
                      children: [for (final c in list) _card(c)],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(SyncConflict c) {
    final keys = {...c.local.keys, ...c.remote.keys}.toList()..sort();
    return Card(
      key: Key('conflict-${c.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${c.entityType == 'entry' ? 'Event' : 'Task'}: ${c.title}',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                    child: _version('Your version', c.local, c.remote, keys,
                        Key('local-${c.id}'))),
                const SizedBox(width: 12),
                Expanded(
                    child: _version('Other app version', c.remote, c.local,
                        keys, Key('remote-${c.id}'))),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  key: Key('keep-local-${c.id}'),
                  onPressed: _busy.contains(c.id)
                      ? null
                      : () => _resolve(c, keepLocal: true),
                  child: const Text('Keep your version'),
                ),
                OutlinedButton(
                  key: Key('keep-remote-${c.id}'),
                  onPressed: _busy.contains(c.id)
                      ? null
                      : () => _resolve(c, keepLocal: false),
                  child: const Text('Keep other app version'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _version(String heading, Map<String, dynamic> mine,
      Map<String, dynamic> other, List<String> keys, Key key) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: Theme.of(context).textTheme.titleSmall),
        for (final k in keys)
          Container(
            color:
                '${mine[k]}' == '${other[k]}' ? null : scheme.tertiaryContainer,
            child: Text('${_fieldNames[k] ?? k}: ${conflictValue(k, mine[k])}'),
          ),
      ],
    );
  }
}
