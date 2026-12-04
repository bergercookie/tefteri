import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tefteri/features/planner/planner_visibility.dart';

import '../../support/fake_api.dart';
import 'planner_helpers.dart';

Map<String, Object?> _connection(String id, String kind, String name) => {
      'id': id,
      'kind': kind,
      'provider': kind == 'tasks' ? 'vikunja' : 'google_calendar',
      'display_name': name,
      'settings': <String, Object?>{},
      'status': 'ok',
      'last_sync_at': null,
      'last_sync_outcome': null,
    };

Map<String, Object?> _calendar(String id, String name,
        {bool enabled = true, String? color}) =>
    {
      'id': id,
      'remote_id': 'remote-$id',
      'name': name,
      'parent_remote_id': null,
      'color': color,
      'enabled': enabled,
      'read_only': false,
    };

FakeApi _api() => plannerApi(
      calendar: [
        calItem('entry', 'e1', 'Standup',
            start: DateTime(2026, 11, 4, 9), containerId: 'k1'),
        calItem('entry', 'e2', 'Dinner',
            start: DateTime(2026, 11, 4, 18), containerId: 'k2'),
        calItem('task', 't1', 'Write report',
            start: DateTime(2026, 11, 4, 12), connectionId: 'c1'),
        calItem('task', 't2', 'Plan trip',
            start: DateTime(2026, 11, 4, 14), connectionId: 'c2'),
      ],
      tasksFor: (_) => [
        dueTask('t1', 'Write report'),
        {...dueTask('t2', 'Plan trip'), 'connection_id': 'c2'},
      ],
      extra: {
        'GET /connections': [
          _connection('c1', 'tasks', 'Home tasks'),
          _connection('c2', 'tasks', 'Work tasks'),
          _connection('cal1', 'calendar', 'Google'),
        ],
        'GET /connections/cal1/containers': [
          _calendar('k1', 'Personal', color: '#ff0000'),
          _calendar('k2', 'Family'),
        ],
      },
    );

/// A long press on a toggle opens the list of single task apps and calendars.
Future<void> _openViews(WidgetTester tester) async {
  await tester.longPress(find.byKey(const Key('planner-tasks-toggle')));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('hides one task provider and one calendar, then shows all',
      (tester) async {
    final api = _api();
    await pumpPlanner(tester, api);
    expect(find.byKey(const Key('task-t2')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e2')), findsOneWidget);

    await _openViews(tester);
    expect(find.byKey(const Key('planner-views-dialog')), findsOneWidget);
    expect(find.byKey(const Key('planner-task-source-c1')), findsOneWidget);
    expect(find.byKey(const Key('planner-task-source-c2')), findsOneWidget);
    expect(find.byKey(const Key('planner-calendar-source-k1')), findsOneWidget);
    expect(find.byKey(const Key('planner-calendar-source-k2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('planner-task-source-c2')));
    await tester.tap(find.byKey(const Key('planner-calendar-source-k2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('planner-views-close')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('task-t1')), findsOneWidget);
    expect(find.byKey(const Key('task-t2')), findsNothing);
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e2')), findsNothing);
    expect(find.byKey(const Key('block-task-t2')), findsNothing);
    expect(api.where('GET /tasks').last.query['exclude_connections'], ['c2']);
    expect(api.where('GET /tasks/counts').last.query['exclude_connections'],
        ['c2']);

    await _openViews(tester);
    await tester.tap(find.byKey(const Key('planner-views-show-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('planner-views-close')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('task-t2')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e2')), findsOneWidget);
  });

  testWidgets('the tasks button hides every task and keeps both panes',
      (tester) async {
    final api = _api();
    await pumpPlanner(tester, api);
    expect(find.byKey(const Key('task-t1')), findsOneWidget);
    expect(find.byKey(const Key('block-task-t1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('planner-tasks-toggle')));
    await tester.pumpAndSettle();

    // No dialog: one tap hides the tasks of every provider.
    expect(find.byKey(const Key('planner-views-dialog')), findsNothing);
    expect(find.byKey(const Key('task-pane')), findsOneWidget);
    expect(find.byKey(const Key('calendar-pane')), findsOneWidget);
    expect(find.byKey(const Key('task-t1')), findsNothing);
    expect(find.byKey(const Key('task-t2')), findsNothing);
    expect(find.byKey(const Key('tasks-hidden')), findsOneWidget);
    expect(find.byKey(const Key('block-task-t1')), findsNothing);
    expect(find.byKey(const Key('block-task-t2')), findsNothing);
    // The events stay.
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('planner-tasks-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-t1')), findsOneWidget);
    expect(find.byKey(const Key('block-task-t1')), findsOneWidget);
    expect(find.byKey(const Key('tasks-hidden')), findsNothing);
  });

  testWidgets('the tasks hidden note has a button that shows them again',
      (tester) async {
    await pumpPlanner(tester, _api());
    await tester.tap(find.byKey(const Key('planner-tasks-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tasks-show')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-t1')), findsOneWidget);
  });

  testWidgets('the calendars button hides every event and keeps both panes',
      (tester) async {
    await pumpPlanner(tester, _api());
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('planner-calendars-toggle')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('planner-views-dialog')), findsNothing);
    expect(find.byKey(const Key('task-pane')), findsOneWidget);
    expect(find.byKey(const Key('calendar-pane')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e1')), findsNothing);
    expect(find.byKey(const Key('block-entry-e2')), findsNothing);
    // The tasks stay, in the list and in the calendar.
    expect(find.byKey(const Key('task-t1')), findsOneWidget);
    expect(find.byKey(const Key('block-task-t1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('planner-calendars-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);
  });

  testWidgets(
      'both buttons off keep both panes, and a choice of one calendar '
      'survives', (tester) async {
    await pumpPlanner(tester, _api());
    await _openViews(tester);
    await tester.tap(find.byKey(const Key('planner-calendar-source-k2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('planner-views-close')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('planner-tasks-toggle')));
    await tester.tap(find.byKey(const Key('planner-calendars-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-pane')), findsOneWidget);
    expect(find.byKey(const Key('calendar-pane')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e1')), findsNothing);

    await tester.tap(find.byKey(const Key('planner-calendars-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);
    expect(
        find.byKey(const Key('block-entry-e2')), findsNothing); // still hidden
  });

  testWidgets('on a phone both tabs stay when the tasks are hidden',
      (tester) async {
    await pumpPlanner(tester, _api(), size: const Size(400, 700));
    await tester.tap(find.byKey(const Key('planner-tasks-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('planner-tabs')), findsOneWidget);
    expect(find.byKey(const Key('tasks-hidden')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tab-calendar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('calendar-pane')), findsOneWidget);
    expect(find.byKey(const Key('block-task-t1')), findsNothing);
  });

  testWidgets('keeps the choice on this device', (tester) async {
    SharedPreferences.setMockInitialValues({
      'planner_show_tasks': false,
      'planner_show_calendar': true,
      'planner_hidden_task_connections': ['c2'],
      'planner_hidden_calendars': ['k2'],
    });
    await pumpPlanner(tester, _api());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('task-pane')), findsOneWidget);
    expect(find.byKey(const Key('tasks-hidden')), findsOneWidget);
    expect(find.byKey(const Key('calendar-pane')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e2')), findsNothing);
    expect(find.byKey(const Key('block-task-t1')), findsNothing);
  });

  testWidgets('the dialog fits a phone screen', (tester) async {
    await pumpPlanner(tester, _api(), size: const Size(360, 640));
    await _openViews(tester);
    expect(find.byKey(const Key('planner-views-dialog')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('both can be off at once, and the choice is stored', () async {
    SharedPreferences.setMockInitialValues({
      'planner_show_tasks': false,
      'planner_show_calendar': false,
    });
    final controller = PlannerVisibilityController();
    addTearDown(controller.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(controller.state.showTasks, isFalse);
    expect(controller.state.showCalendar, isFalse);
  });

  testWidgets('one button hides or shows all the calendars of a connection',
      (tester) async {
    final api = _api();
    await pumpPlanner(tester, api);
    await _openViews(tester);
    final toggle = find.byKey(const Key('planner-calendar-group-toggle-cal1'));
    expect(find.descendant(of: toggle, matching: find.text('Hide all')),
        findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.descendant(of: toggle, matching: find.text('Show all')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('planner-views-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('block-entry-e1')), findsNothing);
    expect(find.byKey(const Key('block-entry-e2')), findsNothing);
    // The tasks stay.
    expect(find.byKey(const Key('block-task-t1')), findsOneWidget);

    await _openViews(tester);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('planner-views-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);
    expect(find.byKey(const Key('block-entry-e2')), findsOneWidget);
  });

  testWidgets('one button hides or shows the tasks of every task app',
      (tester) async {
    final api = _api();
    await pumpPlanner(tester, api);
    await _openViews(tester);
    await tester.tap(find.byKey(const Key('planner-task-sources-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('planner-views-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('block-task-t1')), findsNothing);
    expect(find.byKey(const Key('block-task-t2')), findsNothing);
    expect(find.byKey(const Key('block-entry-e1')), findsOneWidget);
  });
}
