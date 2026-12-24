import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/features/weekly/weekly_screen.dart';

import 'weekly_fake.dart';
import 'weekly_pump.dart';

void main() {
  test('a week with a clock change still counts as one week', () {
    // The spring change in Europe: the week has 167 hours.
    expect(weeksBetween(DateTime(2030, 3, 25), DateTime(2030, 4, 1)), 1);
    expect(weeksBetween(DateTime(2030, 4, 1), DateTime(2030, 3, 25)), -1);
  });

  testWidgets('a look at another step keeps the look-back', (tester) async {
    await pumpWeekly(tester, WeeklyServer(lookBack: sampleLookBack()));
    await tester.enterText(
        find.byKey(const Key('reflection')), 'Fewer meetings');
    await tester.pumpAndSettle();
    await openStep(tester, 'projects');
    await openStep(tester, 'lookBack');
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('reflection')))
            .controller!
            .text,
        'Fewer meetings');
  });

  testWidgets('Enter adds a task and the field keeps the focus',
      (tester) async {
    final server = WeeklyServer(projects: [
      WeeklyServer.project('m1', 'Login flow', tasks: 1),
    ])
      ..chosen.add('m1');
    await pumpWeekly(tester, server);
    await openStep(tester, 'tasks');
    final field = find.byKey(const Key('add-task-field-pp-m1'));
    await tester.enterText(field, 'Write tests');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)));
    expect(editable.focusNode.hasFocus, isTrue);
  });
}
