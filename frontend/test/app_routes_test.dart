import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tefteri/app.dart';
import 'package:tefteri/core/api_client.dart';
import 'package:tefteri/core/auth_controller.dart';
import 'package:tefteri/core/shortcuts/keymap.dart';
import 'package:tefteri/features/admin/admin_settings_screen.dart';
import 'package:tefteri/features/admin/users_screen.dart';
import 'package:tefteri/features/annual/annual_screen.dart';
import 'package:tefteri/features/auth/change_password_screen.dart';
import 'package:tefteri/features/daily/daily_screen.dart';
import 'package:tefteri/features/planner/planner_screen.dart';
import 'package:tefteri/features/settings/checklists_screen.dart';
import 'package:tefteri/features/settings/connections_screen.dart';
import 'package:tefteri/features/settings/settings_screen.dart';
import 'package:tefteri/features/statistics/drilldown_screen.dart';

import 'support/fake_api.dart';

class _SignedIn extends AuthController {
  _SignedIn(super.ref) {
    state = const AuthState(signedIn: true);
  }
}

class _Admin extends AuthController {
  _Admin(super.ref) {
    state = const AuthState(signedIn: true, isAdmin: true);
  }
}

Future<GoRouter> _pump(WidgetTester tester, {bool admin = false}) async {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = FakeApi({
    'GET /calendar': <Object?>[],
    'GET /tasks': <Object?>[],
    'GET /tasks/counts': <String, int>{},
    'GET /connections': <Object?>[],
    'GET /sync/status': {'last_sync_at': null, 'results': <Object?>[]},
    'GET /me/settings': {'random_time_on_date_drop': false},
    'GET /users': <Object?>[],
    'GET /statistics/tasks': fakeStatisticsTasks([
      statTaskJson('o1', 'Fix the gutter'),
    ]),
    'GET /views/day/2026-11-04': {
      'date': '2026-11-04',
      'entries': <Object?>[],
      'tasks': <Object?>[],
      'note': null,
    },
    'GET /annual/2025': annualPlanJson(year: 2025, state: 'past'),
    'GET /monthly/2026-09': monthlyJson(
      month: '2026-09',
      state: 'past',
      focusKnown: false,
    ),
  });
  final dio = Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = api;
  final container = ProviderContainer(overrides: [
    dioProvider.overrideWithValue(dio),
    authControllerProvider.overrideWith(admin ? _Admin.new : _SignedIn.new),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return router;
}

void main() {
  test('the planner is the first view (p) and the day view moves to t', () {
    expect(appViews.first.path, '/');
    expect(appViews.first.label, 'Planner');
    expect(appViews.first.key, 'p');
    final day = appViews.firstWhere((v) => v.label == 'Today');
    expect((day.path, day.key), ('/daily', 't'));
    expect(appViews.where((v) => v.path == '/calendar'), isEmpty);
  });

  testWidgets('the default route is the planner', (tester) async {
    await _pump(tester);
    expect(find.byType(PlannerScreen), findsOneWidget);
    expect(find.byType(DailyScreen), findsNothing);
  });

  testWidgets('the day view is still reachable at /daily', (tester) async {
    final router = await _pump(tester);
    router.go('/daily');
    await tester.pumpAndSettle();
    expect(find.byType(DailyScreen), findsOneWidget);
  });

  testWidgets('an unknown address offers the way home', (tester) async {
    final router = await _pump(tester);
    router.go('/nowhere');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('page-not-found')), findsOneWidget);
    await tester.tap(find.byKey(const Key('page-not-found-home')));
    await tester.pumpAndSettle();
    expect(find.byType(PlannerScreen), findsOneWidget);
  });

  testWidgets('the old /calendar address opens the planner', (tester) async {
    final router = await _pump(tester);
    router.go('/daily');
    await tester.pumpAndSettle();
    router.go('/calendar');
    await tester.pumpAndSettle();
    expect(find.byType(PlannerScreen), findsOneWidget);
  });

  testWidgets('Settings lists Connections and Change password', (tester) async {
    final router = await _pump(tester);
    router.go('/settings');
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byKey(const Key('settings-connections')), findsOneWidget);
    expect(find.byKey(const Key('settings-checklists')), findsOneWidget);
    expect(find.byKey(const Key('settings-password')), findsOneWidget);
    // no administrator page for this user
    expect(find.byKey(const Key('settings-users')), findsNothing);
  });

  testWidgets('Connections opens from Settings and goes back to it',
      (tester) async {
    final router = await _pump(tester);
    router.go('/settings');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-connections')));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectionsScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('back-button')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('Checklists opens from Settings and goes back to it',
      (tester) async {
    final router = await _pump(tester);
    router.go('/settings');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-checklists')));
    await tester.pumpAndSettle();
    expect(find.byType(ChecklistsScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('back-button')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('Change password opens from Settings', (tester) async {
    final router = await _pump(tester);
    router.go('/settings');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-password')));
    await tester.pumpAndSettle();
    expect(find.byType(ChangePasswordScreen), findsOneWidget);
    expect(find.byKey(const Key('back-button')), findsOneWidget);
  });

  testWidgets('an administrator reaches Users through Admin settings',
      (tester) async {
    final router = await _pump(tester, admin: true);
    router.go('/admin');
    await tester.pumpAndSettle();
    expect(find.byType(AdminSettingsScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-users')));
    await tester.pumpAndSettle();
    expect(find.byType(UsersScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('back-button')));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSettingsScreen), findsOneWidget);
  });

  testWidgets('other users cannot open Admin settings or Users',
      (tester) async {
    final router = await _pump(tester);
    router.go('/admin');
    await tester.pumpAndSettle();
    expect(find.byType(AdminSettingsScreen), findsNothing);
    expect(find.byType(PlannerScreen), findsOneWidget);
    router.go('/admin/users');
    await tester.pumpAndSettle();
    expect(find.byType(UsersScreen), findsNothing);
    expect(find.byType(PlannerScreen), findsOneWidget);
  });

  testWidgets('the old addresses still work', (tester) async {
    final router = await _pump(tester, admin: true);
    router.go('/password');
    await tester.pumpAndSettle();
    expect(find.byType(ChangePasswordScreen), findsOneWidget);
    router.go('/users');
    await tester.pumpAndSettle();
    expect(find.byType(UsersScreen), findsOneWidget);
    // Goals live in the annual plan now.
    router.go('/goals');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/annual');
    expect(find.byType(AnnualScreen), findsOneWidget);
  });

  testWidgets('the annual plan opens at the year in the address',
      (tester) async {
    final router = await _pump(tester);
    router.go('/annual?year=2025');
    await tester.pumpAndSettle();
    expect(find.byType(AnnualScreen), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const Key('year-label')),
            matching: find.text('2025')),
        findsOneWidget);
  });

  testWidgets('the drill-down opens at /statistics with its filter',
      (tester) async {
    final router = await _pump(tester);
    router.go('/statistics?period=week&day=2026-11-04&category=off_plan');
    await tester.pumpAndSettle();
    expect(find.byType(DrilldownScreen), findsOneWidget);
    expect(find.text('Fix the gutter'), findsOneWidget);
    expect(find.byKey(const Key('back-button')), findsOneWidget);
  });

  testWidgets('a drill-down link with a wrong filter says so', (tester) async {
    final router = await _pump(tester);
    router.go('/statistics?period=decade');
    await tester.pumpAndSettle();
    expect(find.text('This list cannot be opened.'), findsOneWidget);
  });

  testWidgets('the month and the year open at the day in the address',
      (tester) async {
    final router = await _pump(tester);
    router.go('/month?date=2026-09-15');
    await tester.pumpAndSettle();
    expect(find.text('Sep 2026'), findsOneWidget);
    router.go('/year?date=2025-03-01');
    await tester.pumpAndSettle();
    expect(find.text('2025'), findsOneWidget);
  });
}
