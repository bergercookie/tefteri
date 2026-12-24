import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/features/daily/daily_screen.dart';

import '../../support/fake_api.dart';
import 'planner_helpers.dart';

void main() {
  testWidgets('many tasks at one time leave readable blocks and a count',
      (tester) async {
    final api = plannerApi(extra: {
      'GET /calendar': [
        for (var n = 1; n <= 4; n++)
          {
            'type': 'task',
            'id': 'x$n',
            'title': 'Task number $n',
            'start': DateTime(2026, 11, 2, 10).toUtc().toIso8601String(),
            'end': DateTime(2026, 11, 2, 11).toUtc().toIso8601String(),
            'all_day': false,
          },
      ],
      'GET /tasks/x4': taskJson('x4', 'Task number 4'),
    });
    await pumpPlanner(tester, api);
    final first = find.byKey(const Key('block-task-x1'));
    expect(tester.getSize(first).width, greaterThanOrEqualTo(30));
    expect(find.byKey(const Key('block-task-x4')), findsNothing);
    final more = find.byKey(const Key('more-2026-11-02-600'));
    expect(more, findsOneWidget);
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-item-x4')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-details')), findsOneWidget);
  });

  testWidgets('without a task app the planner says how to connect one',
      (tester) async {
    final api = plannerApi(extra: {
      'GET /connections': const <Object?>[],
      'GET /tasks': const <Object?>[],
    });
    await pumpPlanner(tester, api);
    expect(find.byKey(const Key('no-task-app')), findsOneWidget);
    expect(find.byKey(const Key('no-task-app-connect')), findsOneWidget);
  });

  testWidgets('without a task app the day view says so too', (tester) async {
    final api = FakeApi({
      'GET /connections': const <Object?>[],
      'GET /views/day/2026-11-01': const {
        'date': '2026-11-01',
        'entries': <Object?>[],
        'tasks': <Object?>[],
        'note': null,
      },
    });
    await pumpWithApi(
        tester, api, DailyScreen(initialDate: DateTime(2026, 11, 1)));
    expect(find.byKey(const Key('no-task-app')), findsOneWidget);
  });
}
