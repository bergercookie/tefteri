/// Connections settings screen.
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/app_selection.dart';
import '../../core/event_calendars.dart';
import '../../core/open_url.dart';
import '../../core/shell.dart';
import '../../theme/theme.dart';
import '../projects/projects_api.dart';
import '../projects/unsorted_card.dart';
import 'calendar_choice.dart';
import 'calendar_chooser_dialog.dart';
import 'connection_dialog.dart';
import 'connection_models.dart';
import 'failure_card.dart';
import 'planner_settings_card.dart';
import 'sync_controller.dart';

/// Formats a sync time for display, for example `2026-11-01 09:30`.
String formatSyncTime(DateTime? time) {
  if (time == null) return 'never';
  final t = time.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

String _kindName(String kind) => switch (kind) {
      'tasks' => 'Tasks',
      'calendar' => 'Calendar',
      'notes' => 'Notes',
      _ => kind,
    };

/// The result of the last sync, after its time.
String _outcomeName(String outcome) => switch (outcome) {
      'ok' => ' (OK)',
      'none' => '',
      'unreachable' => ' (not reachable)',
      'auth_expired' || 'needs_attention' => ' (sign in again)',
      _ => ' (failed)',
    };

/// Lists connections with last-sync info and any failures.
class ConnectionsScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const ConnectionsScreen({this.choose, super.key});

  /// Id of a connection whose calendar chooser opens once, after sign-in.
  final String? choose;

  @override
  ConsumerState<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

/// The result of testing a connection: what is wrong (null when nothing), and
/// notes about optional features that the task app lacks.
typedef _Check = ({String? problem, List<String> notes});

_Check _check(String? problem, [List<String> notes = const []]) =>
    (problem: problem, notes: notes);

class _ConnectionsScreenState extends ConsumerState<ConnectionsScreen> {
  bool _autoOpened = false;

  /// A request that adds, saves or removes a connection is running.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) ref.read(syncControllerProvider.notifier).loadStatus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(syncControllerProvider);
    ref.listen<SyncState>(syncControllerProvider, (prev, next) {
      // New projects may have come in: update the reminder to label them.
      if (prev != null && prev.busy && !next.busy) {
        ref.invalidate(unsortedCountProvider);
      }
    });
    final connections = ref.watch(connectionsProvider);
    final choose = widget.choose;
    final target = (choose == null || _autoOpened)
        ? null
        : connections.valueOrNull?.where((c) => c.id == choose).firstOrNull;
    if (target != null) {
      _autoOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _chooseCalendars(target);
      });
    }
    return AppShell(
      title: 'Connections',
      backTo: '/settings',
      body: connections.when(
        loading: () => const Loading(),
        error: (_, __) => _Message(
          'Cannot load connections. Try again.',
          action: TextButton(
            key: const Key('reload-connections'),
            onPressed: () => ref.invalidate(connectionsProvider),
            child: const Text('Retry'),
          ),
        ),
        data: (list) => _buildList(context, sync, list),
      ),
    );
  }

  Widget _buildList(
      BuildContext context, SyncState sync, List<Connection> list) {
    final byId = {for (final c in list) c.id: c};
    // A failing connection comes from the latest sync result or from the
    // status the server reports for the connection.
    final failing = <String, FailureReason>{
      for (final c in list)
        if (c.isFailing)
          c.id: c.status == 'needs_attention'
              ? FailureReason.authExpired
              : FailureReason.other,
    };
    final details = <String, String>{};
    for (final r in sync.results.values) {
      if (r.failed) {
        failing[r.connectionId] = r.effectiveReason;
        if (r.detail != null) details[r.connectionId] = r.detail!;
      } else {
        failing.remove(r.connectionId);
      }
    }
    // A connection that was just added is newer than the last status load.
    var lastSync = sync.lastSyncAt;
    for (final c in list) {
      final at = c.lastSyncAt;
      if (at != null && (lastSync == null || at.isAfter(lastSync))) {
        lastSync = at;
      }
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('sync-all-button'),
              onPressed: sync.busy
                  ? null
                  : () => ref.read(syncControllerProvider.notifier).syncAll(),
              icon: const Icon(Icons.sync),
              label: Text(sync.busy ? 'Syncing...' : 'Sync'),
            ),
            OutlinedButton.icon(
              key: const Key('add-connection'),
              onPressed: _busy ? null : _add,
              icon: const Icon(Icons.add_link),
              label: const Text('Add connection'),
            ),
            Text('Last sync: ${formatSyncTime(lastSync)}'),
          ],
        ),
        if (_busy)
          const Padding(
            key: Key('connection-busy'),
            padding: EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(),
          ),
        if (sync.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(sync.error!, key: const Key('sync-error')),
          ),
        const SizedBox(height: 12),
        const UnsortedCard(),
        for (final entry in failing.entries)
          if (byId[entry.key] != null || sync.results[entry.key] != null)
            FailureCard(
              connectionId: entry.key,
              name:
                  byId[entry.key]?.displayName ?? sync.results[entry.key]!.name,
              reason: entry.value,
              detail: details[entry.key],
              onRetry: () =>
                  ref.read(syncControllerProvider.notifier).retry(entry.key),
              onReconnect: () => _reconnect(byId[entry.key]),
              onOpenSettings: () {
                final c = byId[entry.key];
                if (c != null) _edit(c);
              },
            ),
        if (list.isEmpty) const _Message('No connections yet.'),
        for (final c in list)
          _ConnectionTile(
            connection: c,
            result: sync.results[c.id],
            onEdit: () => _edit(c),
            onRemove: () => _remove(c),
            onChoose: c.provider == ConnectionProvider.googleCalendar.id
                ? () => _chooseCalendars(c)
                : null,
          ),
        const PlannerSettingsCard(),
      ],
    );
  }

  Future<void> _add() async {
    final body = await showAppDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const ConnectionDialog(),
    );
    if (body == null || !mounted) return;
    if (body['provider'] == ConnectionProvider.googleCalendar.id) {
      await _signInWithGoogle(
        'Connect Google Calendar',
        {'display_name': body['display_name']},
      );
      return;
    }
    // The server syncs a new connection at once and answers with the result.
    String? syncProblem;
    await _send('Connected ${body['display_name']}.', (dio) async {
      final r =
          await dio.post<Map<String, dynamic>>('/connections', data: body);
      syncProblem = _firstSyncProblem(r.data?['sync']);
      return r.data?['id'] as String?;
    }, name: '${body['display_name']}', syncProblem: () => syncProblem);
  }

  Future<void> _edit(Connection c) async {
    final body = await showAppDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => ConnectionDialog(initial: c),
    );
    if (body == null || !mounted) return;
    String? syncProblem;
    await _send('Saved ${body['display_name']}.', (dio) async {
      await dio.patch<void>('/connections/${c.id}', data: body);
      // Sync at once, so that the failure of the old settings does not stay.
      try {
        final r = await dio.post<Object?>('/connections/${c.id}/sync');
        syncProblem = _firstSyncProblem(r.data);
      } on DioException {
        // The check below says what is wrong.
      }
      return c.id;
    },
        name: '${body['display_name']}',
        syncProblem: () => syncProblem,
        changed: c.id);
  }

  Future<void> _chooseCalendars(Connection c) async {
    final saved = await showCalendarChooser(context,
        connectionId: c.id, name: c.displayName);
    if (saved && mounted) {
      ref.read(syncControllerProvider.notifier).forget(c.id);
      ref.invalidate(connectionsProvider);
      ref.invalidate(eventCalendarsProvider);
    }
  }

  Future<void> _remove(Connection c) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('remove-dialog'),
        title: Text('Remove ${c.displayName}?'),
        content: const Text('Tefteri deletes the stored token and the copies '
            'of the items. Your data stays in your app.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('remove-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _send('Removed ${c.displayName}.', (dio) async {
      await dio.delete<void>('/connections/${c.id}');
      return null;
    }, changed: c.id);
  }

  /// Runs [request], then reloads the list and shows [done] or the error.
  ///
  /// [request] answers the id of a connection to test, or null. A connection
  /// that was just saved is tested at once, so that a wrong address or token
  /// shows now, with the reason, and not later as a failed sync.
  ///
  /// [syncProblem] tells, after [request], what went wrong in the first sync
  /// of a new connection (null when it worked or did not run).
  Future<void> _send(String done, Future<String?> Function(Dio dio) request,
      {String? name, String? Function()? syncProblem, String? changed}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final dio = ref.read(dioProvider);
      final id = await request(dio);
      if (changed != null && mounted) {
        // Its last result is about the connection as it was.
        ref.read(syncControllerProvider.notifier).forget(changed);
      }
      final check = id == null ? null : await _problemWith(dio, id);
      final problem = check?.problem;
      final syncFailed = syncProblem?.call();
      if (problem == null && syncFailed != null) {
        messenger.showSnackBar(SnackBar(
          key: const Key('connection-sync-failed'),
          duration: const Duration(seconds: 12),
          content: Text(changed == null
              ? '${name ?? 'The connection'} is connected, but its first sync '
                  'failed. $syncFailed'
              : '${name ?? 'The connection'} is saved, but its sync failed. '
                  '$syncFailed'),
        ));
      } else if (problem == null) {
        final notes = check?.notes ?? const <String>[];
        messenger.showSnackBar(SnackBar(
          key: notes.isEmpty ? null : const Key('connection-optional-note'),
          duration: Duration(seconds: notes.isEmpty ? 4 : 12),
          content: Text([done, ...notes].join(' ')),
        ));
      } else {
        messenger.showSnackBar(SnackBar(
          key: const Key('connection-check-failed'),
          duration: const Duration(seconds: 12),
          content: Text('${name ?? 'The connection'} is saved, but it does not '
              'work. $problem'),
        ));
      }
    } on DioException catch (e) {
      final missing = apiErrorCode(e) == 'missing_capability'
          ? missingCapabilitiesOf(e.response?.data)
          : const <String>[];
      if (missing.isNotEmpty && mounted) {
        setState(() => _busy = false);
        await showMissingCapabilities(context,
            appName: name ?? 'The task app', missing: missing);
      } else {
        messenger.showSnackBar(SnackBar(
          key: const Key('connection-error'),
          content: Text(apiErrorMessage(e)),
        ));
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ref.invalidate(connectionsProvider);
    ref.invalidate(unsortedCountProvider);
    ref.invalidate(eventCalendarsProvider);
    ref.read(conflictSignalProvider.notifier).state++;
  }

  /// Reads the result of the first sync from the answer to `POST /connections`:
  /// null when it worked (or the server sent no result), else what went wrong.
  String? _firstSyncProblem(Object? sync) {
    if (sync is! Map || sync['outcome'] == 'ok') return null;
    final detail = sync['detail'] as String?;
    final reason = FailureReason.parse(sync['reason']).message;
    return detail == null || detail.isEmpty ? reason : '$reason $detail';
  }

  /// Asks the server to test connection [id]. Returns what is wrong, or null
  /// when it works (or when the test itself cannot run: the save went well).
  Future<_Check?> _problemWith(Dio dio, String id) async {
    try {
      final r = await dio.post<Map<String, dynamic>>('/connections/$id/check');
      final data = r.data ?? const {};
      final missing = missingCapabilitiesOf(data);
      if (missing.isNotEmpty) {
        return _check(missingCapabilitiesSentence(missing));
      }
      // Optional features that the task app lacks are no problem, but the
      // user should know what they lose.
      if (data['status'] == 'ok') {
        return _check(null, missingOptionalNotes(data));
      }
      final message = data['message'] as String?;
      if (message != null && message.isNotEmpty) return _check(message);
      return _check(FailureReason.parse(data['reason']).message);
    } on DioException {
      return null;
    }
  }

  /// Gets a Google sign-in link from the server and offers to open it.
  Future<void> _signInWithGoogle(
      String title, Map<String, Object?> query) async {
    final messenger = ScaffoldMessenger.of(context);
    final Object? url;
    try {
      final r = await ref.read(dioProvider).get<Map<String, dynamic>>(
          '/connections/google/authorize',
          queryParameters: query);
      url = r.data?['url'];
    } on DioException catch (e) {
      messenger.showSnackBar(SnackBar(
        key: const Key('connection-error'),
        content: Text(apiErrorMessage(e)),
      ));
      return;
    }
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: url == null
            ? const Text('The server gave no sign-in link.')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Sign in on the Google page. Then come back to '
                      'this screen.'),
                  const SizedBox(height: 8),
                  SelectableText('$url',
                      key: const Key('sign-in-link'),
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (url != null)
            FilledButton.icon(
              key: const Key('open-sign-in'),
              // Opened from the tap itself, so the browser does not block
              // the new tab.
              onPressed: () {
                ref.read(openUrlProvider)(Uri.parse('$url'));
                Navigator.of(context).pop();
              },
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open Google sign-in'),
            ),
        ],
      ),
    );
    ref.invalidate(connectionsProvider);
  }

  Future<void> _reconnect(Connection? c) async {
    if (c == null) return;
    if (c.provider == ConnectionProvider.googleCalendar.id) {
      // The id makes the server fix this connection in place, not add another
      // one for the same account.
      await _signInWithGoogle('Reconnect ${c.displayName}', {
        'connection_id': c.id,
      });
      return;
    }
    // Apps with a token: enter the new token in the edit dialog.
    await _edit(c);
  }
}

class _ConnectionTile extends ConsumerWidget {
  const _ConnectionTile({
    required this.connection,
    required this.onEdit,
    required this.onRemove,
    this.onChoose,
    this.result,
  });

  final Connection connection;
  final SyncResult? result;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final outcome = result?.outcome ?? connection.lastSyncOutcome ?? 'none';
    final at = connection.lastSyncAt;
    final url = connection.settings['base_url'];
    final count = onChoose == null
        ? null
        : ref.watch(calendarCountProvider(connection.id)).valueOrNull;
    final tile = ListTile(
      key: Key('connection-${connection.id}'),
      title: Text(connection.displayName),
      subtitle: Text(
        '${_kindName(connection.kind)} · '
        '${ConnectionProvider.byId(connection.provider)?.label ?? connection.provider}'
        '${url == null ? '' : ' · $url'}\n'
        'Last sync: ${formatSyncTime(at)}${_outcomeName(outcome)}'
        '${count == null ? '' : '\n${count.on} of ${count.total} calendars'}',
      ),
      isThreeLine: true,
      leading: Icon(
        outcome == 'ok' ? Icons.check_circle : Icons.warning_amber,
      ),
      trailing: Wrap(children: [
        IconButton(
          key: Key('edit-${connection.id}'),
          tooltip: 'Edit',
          icon: const Icon(Icons.edit_outlined),
          onPressed: onEdit,
        ),
        IconButton(
          key: Key('remove-${connection.id}'),
          tooltip: 'Remove',
          icon: const Icon(Icons.delete_outline),
          onPressed: onRemove,
        ),
      ]),
    );
    if (onChoose == null) return tile;
    return Column(children: [
      tile,
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: Space.lg),
          child: OutlinedButton.icon(
            key: Key('choose-calendars-${connection.id}'),
            onPressed: onChoose,
            icon: const Icon(Icons.calendar_month_outlined),
            label: const Text('Choose calendars'),
          ),
        ),
      ),
    ]);
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => EmptyState(
        icon: Icons.link_outlined,
        message: text,
        action: action,
      );
}
