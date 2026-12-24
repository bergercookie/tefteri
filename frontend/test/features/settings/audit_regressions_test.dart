import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/features/admin/users_screen.dart';
import 'package:tefteri/features/auth/login_screen.dart';
import 'package:tefteri/features/conflicts/conflicts_screen.dart';
import 'package:tefteri/features/settings/connection_dialog.dart';
import 'package:tefteri/features/settings/connections_screen.dart';

import '../../support/fake_api.dart';

const _connection = {
  'id': 'c1',
  'kind': 'tasks',
  'provider': 'vikunja',
  'display_name': 'Home tasks',
  'status': 'needs_attention',
  'last_sync_at': '2026-11-01T09:30:00Z',
  'last_sync_outcome': 'auth_expired',
};

/// `GET /sync/status` as the server answers it.
const _status = [
  {
    'connection_id': 'c1',
    'name': 'Home tasks',
    'status': 'needs_attention',
    'last_sync_at': '2026-11-01T09:30:00Z',
    'last_sync_outcome': 'auth_expired',
  }
];

void main() {
  testWidgets('a broken connection stays broken after the status loads',
      (tester) async {
    await pumpWithApi(
        tester,
        FakeApi({
          'GET /connections': [_connection],
          'GET /sync/status': _status,
        }),
        const ConnectionsScreen());
    expect(find.byKey(const Key('failure-c1')), findsOneWidget);
    expect(
        find.text('Your credentials expired or were revoked.'), findsOneWidget);
    final local = DateTime.parse('2026-11-01T09:30:00Z').toLocal();
    expect(find.text('Last sync: ${formatSyncTime(local)}'), findsOneWidget);
  });

  testWidgets('a removed connection takes its failure card with it',
      (tester) async {
    var removed = false;
    await pumpWithApi(
        tester,
        FakeApi({
          'GET /connections': (_) => removed ? <Object>[] : [_connection],
          'GET /sync/status': _status,
          'DELETE /connections/c1': (_) {
            removed = true;
            return <String, Object>{};
          },
        }),
        const ConnectionsScreen());
    await tester.tap(find.byKey(const Key('remove-c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('remove-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('failure-c1')), findsNothing);
  });

  testWidgets('the connections page fits a phone', (tester) async {
    await pumpWithApi(
        tester,
        FakeApi({
          'GET /connections': [_connection],
          'GET /sync/status': _status,
        }),
        const ConnectionsScreen(),
        size: const Size(360, 2400));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.textContaining('Last sync:').first).width,
        greaterThan(150));
  });

  testWidgets('a refused new user keeps what was typed', (tester) async {
    final api = FakeApi({
      'GET /users': <Object>[],
      'POST /users':
          const ApiFailure(422, 'The password is too short.', 'invalid'),
    });
    await pumpWithApi(tester, api, const UsersScreen(),
        size: const Size(360, 800));
    await tester.tap(find.byKey(const Key('add-user')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('new-username')), 'bob');
    await tester.enterText(find.byKey(const Key('new-password')), 'x');
    await tester.tap(find.byKey(const Key('new-save')));
    await tester.pumpAndSettle();
    expect(find.text('The password is too short.'), findsOneWidget);
    expect(find.text('bob'), findsOneWidget);
  });

  testWidgets('a second Enter does not send a second sign in', (tester) async {
    final api = FakeApi({
      'POST /auth/login':
          const ApiFailure(401, 'Wrong password', 'invalid_credentials'),
    });
    await pumpWithApi(tester, api, const LoginScreen(showServer: false));
    await tester.enterText(find.byKey(const Key('username')), ' ann ');
    await tester.enterText(find.byKey(const Key('password')), 'pw');
    await tester.tap(find.byKey(const Key('login-button')));
    await tester.tap(find.byKey(const Key('login-button')));
    await tester.pumpAndSettle();
    final sent = api.where('POST /auth/login');
    expect(sent, hasLength(1));
    expect((sent.single.data! as Map)['username'], 'ann');
  });

  testWidgets('a conflict shows readable fields', (tester) async {
    await pumpWithApi(
        tester,
        FakeApi({
          'GET /conflicts': [
            {
              'id': 'k1',
              'entity_type': 'entry',
              'entity_id': 'e1',
              'local_snapshot': {
                'title': 'Standup',
                'start': '2026-11-01T09:00:00+00:00'
              },
              'remote_snapshot': {'title': 'Daily', 'start': null},
            }
          ]
        }),
        const ConflictsScreen());
    expect(find.text('Event: Standup'), findsOneWidget);
    final start = conflictValue('start', '2026-11-01T09:00:00+00:00');
    expect(start, isNot(contains('T')));
    expect(find.text('start: null'), findsNothing);
    expect(find.text('Start: $start'), findsOneWidget);
    // The menu counts the open conflicts.
    expect(find.byKey(const Key('nav-badge')), findsOneWidget);
  });

  testWidgets('typing a name replaces the filled-in one', (tester) async {
    await pumpWithApi(
        tester, FakeApi({}), const Scaffold(body: ConnectionDialog()));
    final field = find.byKey(const Key('new-connection-name'));
    await tester.tap(field);
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(field).controller!;
    expect(controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 7));
  });

  testWidgets('the header knows the sync of a new connection', (tester) async {
    await pumpWithApi(
        tester,
        FakeApi({
          'GET /connections': [
            {..._connection, 'status': 'ok', 'last_sync_outcome': 'ok'}
          ],
          'GET /sync/status': <Object>[],
        }),
        const ConnectionsScreen());
    final local = DateTime.parse('2026-11-01T09:30:00Z').toLocal();
    expect(find.text('Last sync: ${formatSyncTime(local)}'), findsOneWidget);
    expect(find.textContaining('Tasks · Vikunja'), findsOneWidget);
  });
}
