import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/core/planning_models.dart';
import 'package:tefteri/features/planner/details_dialogs.dart';
import 'package:tefteri/features/planner/new_event_dialog.dart';
import 'package:tefteri/features/planner/new_task_dialog.dart';
import 'package:tefteri/features/planner/time_grid.dart';

import '../../support/fake_api.dart';

/// A page with one button that runs [open].
Widget _page(void Function(BuildContext) open) => Scaffold(
      body: Builder(
        builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () => open(context),
            child: const Text('open')),
      ),
    );

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
}

Future<void> _tapBeside(WidgetTester tester) async {
  await tester.tapAt(const Offset(5, 5));
  await tester.pumpAndSettle();
}

FakeApi _api() => FakeApi({
      'GET /connections': [connectionJson('c1', 'tasks', 'Home tasks')],
      'GET /connections/c1/containers': const [
        {'id': 'p1', 'remote_id': '1', 'name': 'Inbox'},
      ],
      'GET /connections/c1/labels': const <Object?>[],
    });

void main() {
  testWidgets('a tap beside a new task with a title asks first',
      (tester) async {
    await pumpWithApi(tester, _api(), _page(showNewTaskDialog));
    await _open(tester);
    await tester.enterText(find.byKey(const Key('new-task-title')), 'Keep me');
    await tester.pump();
    await _tapBeside(tester);
    expect(find.byKey(const Key('discard-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-keep')));
    await tester.pumpAndSettle();
    expect(find.text('Keep me'), findsOneWidget);
    // Esc is the same as a tap beside the pop-up.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discard-yes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new-task-dialog')), findsNothing);
  });

  testWidgets('an empty new task closes at once, and reads the projects again',
      (tester) async {
    final api = _api();
    await pumpWithApi(tester, api, _page(showNewTaskDialog));
    await _open(tester);
    await _tapBeside(tester);
    expect(find.byKey(const Key('new-task-dialog')), findsNothing);
    await _open(tester);
    expect(api.where('GET /connections/c1/containers'), hasLength(2));
  });

  testWidgets('a new event with a title asks before it closes', (tester) async {
    await pumpWithApi(tester, _api(),
        _page((c) => showNewEventDialog(c, start: DateTime(2026, 11, 2, 10))));
    await _open(tester);
    await tester.enterText(find.byKey(const Key('new-event-title')), 'Lunch');
    await tester.pump();
    await _tapBeside(tester);
    expect(find.byKey(const Key('discard-confirm')), findsOneWidget);
  });

  testWidgets('a task that is opened again is read again', (tester) async {
    var title = 'Old title';
    final api = FakeApi({
      'GET /tasks/t1': (Object? _) => taskJson('t1', title),
    });
    await pumpWithApi(
        tester, api, _page((c) => showTaskDetails(c, taskId: 't1')));
    await _open(tester);
    expect(find.text('Old title'), findsOneWidget);
    await _tapBeside(tester);
    title = 'New title';
    await _open(tester);
    expect(find.text('New title'), findsOneWidget);
    expect(find.text('Old title'), findsNothing);
  });

  testWidgets('a very long event can get a new title', (tester) async {
    final event = CalendarItem.fromJson(const {
      'type': 'entry',
      'id': 'e1',
      'title': 'Sabbatical',
      'start': '2026-11-02T09:00:00Z',
      'end': '2026-12-20T09:00:00Z',
      'all_day': false,
    });
    final api =
        FakeApi({'PATCH /calendar/entries/e1': const <String, Object?>{}});
    await pumpWithApi(tester, api, _page((c) => showEventDetails(c, event)));
    await _open(tester);
    await tester.enterText(
        find.byKey(const Key('event-edit-title')), 'Long leave');
    await tester.pump();
    await tester.tap(find.byKey(const Key('event-edit-save')));
    await tester.pumpAndSettle();
    expect(api.where('PATCH /calendar/entries/e1').single.data,
        {'title': 'Long leave'});
  });

  test('the grid places a block by the clock, also on a summer time change',
      () {
    // The days that the clocks change in Europe. In a zone with no change the
    // two ways to count give the same minutes.
    for (final day in [DateTime(2026, 3, 29), DateTime(2026, 10, 25)]) {
      expect(minutesOfDay(DateTime(day.year, day.month, day.day, 10, 30)), 630);
    }
  });
}
