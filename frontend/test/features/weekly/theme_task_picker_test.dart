import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_api.dart';
import 'weekly_fake.dart';
import 'weekly_pump.dart';

WeeklyServer _server({int tasks = 1, bool theme = true}) => WeeklyServer(
      projects: [
        WeeklyServer.project('m1', 'Login flow',
            tasks: tasks,
            theme: theme ? 'th1' : null,
            themeName: theme ? 'Open source' : null),
      ],
    )
      ..chosen.add('m1')
      ..themeTasks['m1'] = [
        {'id': 'th-a', 'title': 'Review the license', 'due_day': null},
        {'id': 'th-b', 'title': 'Write the changelog', 'due_day': '2030-03-08'},
        {'id': 'th-c', 'title': 'Fix the logo', 'due_day': null},
      ];

Future<void> _open(WidgetTester tester) async {
  await tapKey(tester, 'theme-pick-open-pp-m1');
}

void main() {
  testWidgets('a milestone with a theme can search the tasks of the theme',
      (tester) async {
    final api = await pumpWeekly(tester, _server());
    await openStep(tester, 'tasks');
    expect(find.text('Add tasks from "Open source"'), findsOneWidget);
    await _open(tester);

    // The list starts with every open task of the theme.
    expect(find.byKey(const Key('theme-pick-pp-m1-th-a')), findsOneWidget);
    expect(find.byKey(const Key('theme-pick-pp-m1-th-b')), findsOneWidget);
    expect(find.text('Due Fri 8 Mar'), findsOneWidget);

    await tester.enterText(
        find.byKey(const Key('theme-pick-field-pp-m1')), 'LOGO');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('theme-pick-pp-m1-th-c')), findsOneWidget);
    expect(find.byKey(const Key('theme-pick-pp-m1-th-a')), findsNothing);
    expect(
        api.where('GET /weekly/$weekKey/projects/pp-m1/theme-tasks').last.query,
        {'q': 'LOGO'});

    await tester.enterText(
        find.byKey(const Key('theme-pick-field-pp-m1')), 'zzz');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('theme-pick-empty-pp-m1')), findsOneWidget);
  });

  testWidgets('a task of the theme joins the milestone and needs a day',
      (tester) async {
    final api = await pumpWeekly(tester, _server());
    await openStep(tester, 'tasks');
    await _open(tester);
    await tapKey(tester, 'theme-pick-add-pp-m1-th-a');

    expect(
        api
            .where('POST /weekly/$weekKey/projects/pp-m1/existing-tasks')
            .single
            .data,
        {'task_id': 'th-a'});
    // It is in the milestone now, with no day, and gone from the search.
    expect(find.byKey(const Key('task-th-a')), findsOneWidget);
    expect(find.byKey(const Key('theme-pick-pp-m1-th-a')), findsNothing);
    expect(find.byKey(const Key('theme-pick-pp-m1-th-b')), findsOneWidget);
    expect(find.text('2 tasks still without a day.'), findsOneWidget);
    // A day makes it part of the week.
    await tapKey(tester, 'day-th-a-2030-03-06');
    expect(textKey('day-progress', '1 of 2 tasks have a day'), findsOneWidget);
  });

  testWidgets('an empty milestone offers the search too', (tester) async {
    await pumpWeekly(tester, _server(tasks: 0));
    await openStep(tester, 'tasks');
    expect(find.byKey(const Key('no-tasks-msg-pp-m1')), findsOneWidget);
    await _open(tester);
    await tapKey(tester, 'theme-pick-add-pp-m1-th-b');
    expect(find.byKey(const Key('task-th-b')), findsOneWidget);
    expect(find.byKey(const Key('no-tasks-msg-pp-m1')), findsNothing);
  });

  testWidgets('a milestone with no theme has no search', (tester) async {
    await pumpWeekly(tester, _server(theme: false));
    await openStep(tester, 'tasks');
    expect(find.byKey(const Key('theme-pick-open-pp-m1')), findsNothing);
    expect(find.byKey(const Key('add-task-field-pp-m1')), findsOneWidget);
  });

  testWidgets('a committed plan has no search', (tester) async {
    final server = _server()..status = 'committed';
    await pumpWeekly(tester, server);
    await openStep(tester, 'tasks');
    expect(find.byKey(const Key('theme-pick-open-pp-m1')), findsNothing);
  });

  testWidgets('a refused move shows why and keeps the task in the list',
      (tester) async {
    await pumpWeekly(tester, _server(), extra: {
      'POST /weekly/$weekKey/projects/pp-m1/existing-tasks': const ApiFailure(
          409,
          'Your task app cannot move tasks between projects.',
          'not_supported'),
    });
    await openStep(tester, 'tasks');
    await _open(tester);
    await tapKey(tester, 'theme-pick-add-pp-m1-th-a');
    expect(find.byKey(const Key('theme-pick-error-pp-m1')), findsOneWidget);
    expect(find.textContaining('cannot move tasks'), findsOneWidget);
    expect(find.byKey(const Key('theme-pick-pp-m1-th-a')), findsOneWidget);
  });
}
