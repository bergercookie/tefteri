import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tefteri/core/api_client.dart';
import 'package:tefteri/core/api_error.dart';
import 'package:tefteri/core/auth_controller.dart';
import 'package:tefteri/core/reminder_sync.dart';
import 'package:tefteri/core/session_scope.dart';
import 'package:tefteri/features/settings/planner_settings_card.dart';

import '../support/fake_api.dart';

class _Reminders extends NoReminderSync {
  int synced = 0;

  @override
  Future<void> sync() async => synced++;
}

ProviderContainer _container(FakeApi api, _Reminders reminders) {
  final container = ProviderContainer(overrides: [
    reminderSyncProvider.overrideWithValue(reminders),
  ]);
  container.read(dioProvider).httpClientAdapter = api;
  return container;
}

FakeApi _api(Object tasks) => FakeApi({
      'POST /auth/login': {'token': 't1'},
      'GET /auth/me': {'is_admin': true},
      'POST /auth/logout': const NoContent(),
      'GET /tasks': tasks,
    });

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a refused session signs the user out and says why', () async {
    final reminders = _Reminders();
    final container = _container(
        _api(const ApiFailure(401, 'Invalid session', 'not_authenticated')),
        reminders);
    addTearDown(container.dispose);
    await container.read(authControllerProvider.notifier).login('a', 'b');
    await expectLater(container.read(dioProvider).get<Object?>('/tasks'),
        throwsA(isA<DioException>()));
    await pumpEventQueue();
    final auth = container.read(authControllerProvider);
    expect(auth.signedIn, isFalse);
    expect(auth.error, sessionEndedMessage);
    expect(container.read(tokenStoreProvider), isNull);
    expect(reminders.synced, 1);
  });

  test('a wrong password on another route keeps the session', () async {
    final container = _container(
        _api(const ApiFailure(401, 'Wrong password', 'invalid_credentials')),
        _Reminders());
    addTearDown(container.dispose);
    await container.read(authControllerProvider.notifier).login('a', 'b');
    await expectLater(container.read(dioProvider).get<Object?>('/tasks'),
        throwsA(isA<DioException>()));
    await pumpEventQueue();
    expect(container.read(authControllerProvider).signedIn, isTrue);
  });

  test('an offline start still knows an administrator', () async {
    SharedPreferences.setMockInitialValues({'session_is_admin': true});
    final container = ProviderContainer(overrides: [
      tokenStoreProvider.overrideWith((_) => TokenStore('t', true)),
    ]);
    addTearDown(container.dispose);
    container.read(dioProvider).httpClientAdapter = FakeApi({
      'GET /auth/me': (RequestOptions o) => throw DioException.connectionError(
          requestOptions: o, reason: 'offline'),
    });
    await container.read(authControllerProvider.notifier).restore();
    expect(container.read(authControllerProvider).isAdmin, isTrue);
  });

  test('the settings are asked again after the sign-in', () async {
    var signedIn = false;
    final container = _container(
        FakeApi({
          'POST /auth/login': (RequestOptions o) {
            signedIn = true;
            return {'token': 't1'};
          },
          'GET /auth/me': {'is_admin': false},
          'GET /me/settings': (RequestOptions o) => signedIn
              ? {'random_time_on_date_drop': true}
              : const ApiFailure(
                  401, 'Authentication required', 'not_authenticated'),
        }),
        _Reminders());
    addTearDown(container.dispose);
    container.listen(userSettingsProvider, (_, __) {});
    await expectLater(container.read(userSettingsProvider.future),
        throwsA(isA<DioException>()));
    await container.read(authControllerProvider.notifier).login('a', 'b');
    final settings = await container.read(userSettingsProvider.future);
    expect(settings.randomTimeOnDateDrop, isTrue);
  });

  testWidgets('a sign out throws away what the user loaded', (tester) async {
    var loads = 0;
    final data = FutureProvider<int>((ref) async => ++loads);
    late ProviderContainer current;
    final first = _container(_api(const <Object>[]), _Reminders());
    await tester.pumpWidget(SessionScope(
      container: first,
      renew: (old) => renewSession(old, overrides: [
        reminderSyncProvider.overrideWithValue(_Reminders()),
      ]),
      child: Consumer(builder: (context, ref, _) {
        current = ProviderScope.containerOf(context);
        return Text('load ${ref.watch(data).valueOrNull}',
            textDirection: TextDirection.ltr);
      }),
    ));
    await tester.runAsync(
        () => first.read(authControllerProvider.notifier).login('a', 'b'));
    await tester.pumpAndSettle();
    expect(find.text('load 1'), findsOneWidget);

    await tester
        .runAsync(() => first.read(authControllerProvider.notifier).expire());
    await tester.pumpAndSettle();

    expect(current, isNot(same(first)));
    expect(find.text('load 2'), findsOneWidget);
    expect(current.read(authControllerProvider).error, sessionEndedMessage);
  });

  test('a list of validation problems reads as sentences', () {
    final request = RequestOptions(path: '/users');
    final error = DioException(
      requestOptions: request,
      response: Response<Object?>(requestOptions: request, data: {
        'detail': [
          {
            'loc': ['body', 'username'],
            'msg': 'String should have at least 1 character',
          }
        ]
      }),
    );
    expect(apiErrorMessage(error),
        'username: String should have at least 1 character');
  });
}
