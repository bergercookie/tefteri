@Tags(['screenshots'])
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/features/planner/planner_screen.dart';
import 'package:tefteri/features/planner/time_grid.dart';

import 'fixtures.dart';
import 'screenshot_helper.dart';

String _iso(DateTime t) => t.toUtc().toIso8601String();

Map<String, Object?> _item(String type, String id, String title, DateTime start,
        {DateTime? end,
        bool allDay = false,
        String? status,
        String? color,
        String? project}) =>
    {
      'type': type,
      'id': id,
      'title': title,
      'start': _iso(start),
      'end': _iso(end ?? start.add(const Duration(hours: 1))),
      'all_day': allDay,
      'connection_id': type == 'task' ? 'c1' : 'c2',
      if (status != null) 'status': status,
      'clipped_start': false,
      if (project != null) 'project': project,
      if (color != null) 'color': color,
    };

Map<String, Object?> _task(String id, String title, {DateTime? due}) => {
      ...taskJson(id, title),
      'due_at': due == null ? null : _iso(due),
      'scheduled_start':
          due == null ? null : _iso(due.subtract(const Duration(hours: 1))),
      'scheduled_end': due == null ? null : _iso(due),
    };

final _calendar = [
  _item('entry', 'e1', 'Team standup', DateTime(2026, 11, 2, 9),
      end: DateTime(2026, 11, 2, 9, 30), color: '#039be5'),
  _item('task', 't1', 'Write the release notes', DateTime(2026, 11, 2, 10),
      project: 'Website'),
  _item('task', 't4', 'Update the road map', DateTime(2026, 11, 2, 14),
      project: 'Website'),
  _item('entry', 'e3', 'Design review', DateTime(2026, 11, 3, 14),
      color: '#33b679'),
  _item('task', 't3', 'Prepare the demo', DateTime(2026, 11, 3, 14, 30),
      end: DateTime(2026, 11, 3, 15, 30), project: 'Launch'),
  _item('entry', 'e2', 'Dentist', DateTime(2026, 11, 4, 16), color: '#8e24aa'),
  _item('task', 't5', 'Pay the invoice', DateTime(2026, 11, 5),
      end: DateTime(2026, 11, 6), allDay: true, project: 'Taxes'),
  _item('task', 't6', 'Send the report', DateTime(2026, 11, 4, 11),
      status: 'done', project: 'Website'),
];

final _open = [
  _task('t2', 'Buy a birthday present'),
  _task('t4', 'Update the road map', due: DateTime(2026, 11, 2, 15)),
  _task('t7', 'Book the train tickets'),
];

const _counts = {
  'today': 2,
  'tomorrow': 1,
  'week': 5,
  'all': 7,
  'none': 3,
  'overdue': 1,
};

FakeApi _api([Map<String, Object?> extra = const {}]) => FakeApi({
      'GET /calendar': _calendar,
      'GET /tasks': (o) => switch (o.queryParameters['q']) {
            'road' => [_open[1]],
            _ when o.queryParameters['due'] == 'overdue' => [
                _task('t8', 'File the tax form',
                    due: DateTime(2026, 10, 30, 9)),
              ],
            _ => _open,
          },
      'GET /tasks/counts': _counts,
      ...extra,
    });

/// A fixed time, so the red line is in the same place in every image.
DateTime _now() => DateTime(2026, 11, 4, 10, 30);

final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  testWidgets('planner: tasks left, calendar right', (tester) async {
    await pumpScreen(
        tester, _api(), PlannerScreen(initialDate: day, clock: _now));
    await saveScreenshot('planner-split');
  });

  testWidgets('planner: filter overdue', (tester) async {
    await pumpScreen(
        tester, _api(), PlannerScreen(initialDate: day, clock: _now));
    await tester.tap(find.byKey(const Key('filter-overdue')));
    await tester.pumpAndSettle();
    await saveScreenshot('planner-filter-overdue');
  });

  testWidgets('planner: search', (tester) async {
    await pumpScreen(
        tester, _api(), PlannerScreen(initialDate: day, clock: _now));
    await tester.enterText(find.byKey(const Key('task-search')), 'road');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await saveScreenshot('planner-search');
  });

  testWidgets('planner: dragging a task over the calendar', (tester) async {
    await pumpScreen(
        tester,
        _api({'PUT /tasks/t2/schedule': _task('t2', 'Buy a birthday present')}),
        PlannerScreen(initialDate: day, clock: _now));
    final from = tester.getCenter(find.byKey(const Key('task-t2')));
    final column =
        tester.getTopLeft(find.byKey(const Key('day-column-2026-11-05')));
    final to = column + Offset(30, minutesToOffset(13 * 60 + 40));
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(24, 0));
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump(const Duration(milliseconds: 400));
    await saveScreenshot('planner-drag');
    await gesture.up();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }, variant: _linux);

  testWidgets('planner: the save failed', (tester) async {
    await pumpScreen(
        tester,
        _api({
          'PUT /tasks/t2/schedule': const ApiFailure(
              502,
              'Home tasks cannot be reached. Nothing was changed.',
              'backend_unavailable'),
        }),
        PlannerScreen(initialDate: day, clock: _now));
    final from = tester.getCenter(find.byKey(const Key('task-t2')));
    final column =
        tester.getTopLeft(find.byKey(const Key('day-column-2026-11-05')));
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(24, 0));
    await tester.pump();
    await gesture.moveTo(column + Offset(30, minutesToOffset(13 * 60 + 40)));
    await tester.pump();
    await gesture.up();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    await saveScreenshot('planner-save-failed');
  }, variant: _linux);

  testWidgets('planner: small screen, tasks tab', (tester) async {
    await pumpScreen(
        tester, _api(), PlannerScreen(initialDate: day, clock: _now),
        size: const Size(420, 760));
    await saveScreenshot('planner-narrow-tasks');
  });

  testWidgets('planner: small screen, choose a time', (tester) async {
    await pumpScreen(
        tester, _api(), PlannerScreen(initialDate: day, clock: _now),
        size: const Size(420, 760));
    await tester.tap(find.byKey(const Key('schedule-task-t2')));
    await tester.pumpAndSettle();
    await saveScreenshot('planner-narrow-schedule');
  });

  testWidgets('planner: task details pop-up', (tester) async {
    await pumpScreen(
        tester,
        _api({
          'GET /tasks/t4': {
            ..._task('t4', 'Update the road map',
                due: DateTime(2026, 11, 2, 15)),
            'description':
                'Add the Q1 goals.\nAsk the team for feedback before Friday.',
            'project': 'Product',
            'labels': ['roadmap', 'q1'],
            'url': 'https://vikunja.example.com/tasks/4',
          },
        }),
        PlannerScreen(initialDate: day, clock: _now));
    await tester.tap(find.byKey(const Key('task-t4')));
    await tester.pumpAndSettle();
    await saveScreenshot('planner-task-details');
  });

  testWidgets('planner: a right click on an empty slot', (tester) async {
    await pumpScreen(
        tester, _api(), PlannerScreen(initialDate: day, clock: _now));
    final column =
        tester.getTopLeft(find.byKey(const Key('day-column-2026-11-05')));
    await tester.tapAt(column + Offset(40, minutesToOffset(12 * 60 + 20)),
        buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await saveScreenshot('planner-slot-menu');
  });

  testWidgets('planner: choose what the planner shows', (tester) async {
    await pumpScreen(
        tester,
        _api({
          'GET /connections': connections,
          'GET /connections/c2/containers': [
            {
              'id': 'k1',
              'remote_id': 'work',
              'name': 'Work',
              'parent_remote_id': null,
              'color': '#039be5',
              'enabled': true,
              'read_only': false,
            },
            {
              'id': 'k2',
              'remote_id': 'family',
              'name': 'Family',
              'parent_remote_id': null,
              'color': '#33b679',
              'enabled': true,
              'read_only': false,
            },
            {
              'id': 'k3',
              'remote_id': 'holidays',
              'name': 'Holidays',
              'parent_remote_id': null,
              'color': null,
              'enabled': false,
              'read_only': true,
            },
          ],
        }),
        PlannerScreen(initialDate: day, clock: _now));
    await tester.longPress(find.byKey(const Key('planner-tasks-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('planner-calendar-source-k2')));
    await tester.pumpAndSettle();
    await saveScreenshot('planner-views');
  });

  testWidgets('planner: adding an event', (tester) async {
    await pumpScreen(
        tester,
        _api({
          'GET /me/settings': {
            'random_time_on_date_drop': false,
            'event_invitees': ['sam@example.com', 'kim@example.org'],
          },
          'GET /connections': [
            connectionJson('c2', 'calendar', 'Google (work)'),
          ],
          'GET /connections/c2/containers': [
            {
              'id': 'k1',
              'remote_id': 'work',
              'name': 'Work',
              'color': '#039be5',
              'enabled': true,
              'read_only': false,
            },
            {
              'id': 'k2',
              'remote_id': 'family',
              'name': 'Family',
              'color': '#33b679',
              'enabled': true,
              'read_only': false,
            },
          ],
        }),
        PlannerScreen(initialDate: day, clock: _now));
    final column =
        tester.getTopLeft(find.byKey(const Key('day-column-2026-11-05')));
    await tester.tapAt(column + Offset(40, minutesToOffset(12 * 60 + 20)),
        buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('slot-new-event')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('new-event-title')), 'Lunch with Sam');
    await tester.pumpAndSettle();
    await tester.ensureVisible(
        find.byKey(const Key('new-event-invitee-sam@example.com')));
    await tester
        .tap(find.byKey(const Key('new-event-invitee-sam@example.com')));
    await tester.pumpAndSettle();
    await saveScreenshot('planner-new-event');
  });

  testWidgets('planner: changing an event', (tester) async {
    await pumpScreen(
        tester,
        _api({
          'GET /calendar': [
            for (final item in _calendar)
              if (item['id'] == 'e1')
                {
                  ...item,
                  'location': 'Room 4',
                  'description': 'Roadmap and hiring. Bring the numbers.',
                  'calendar': 'Work',
                }
              else
                item,
          ],
        }),
        PlannerScreen(initialDate: day, clock: _now));
    await tester.tap(find.byKey(const Key('block-entry-e1')));
    await tester.pumpAndSettle();
    await saveScreenshot('planner-event-edit');
  });
}
