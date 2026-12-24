import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tefteri/features/week/week_screen.dart';

import '../../support/fake_api.dart';

class _Leave extends StatefulWidget {
  const _Leave();

  @override
  State<_Leave> createState() => _LeaveState();
}

class _LeaveState extends State<_Leave> {
  bool _shown = true;

  @override
  Widget build(BuildContext context) => Column(children: [
        TextButton(
          key: const Key('leave'),
          onPressed: () => setState(() => _shown = !_shown),
          child: const Text('leave'),
        ),
        Expanded(
            child: _shown
                ? WeekScreen(initialDate: DateTime(2026, 11, 4))
                : const SizedBox()),
      ]);
}

void main() {
  testWidgets('the week is read again when the page is opened again',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FakeApi({
      'GET /views/week/2026-11-02':
          periodJson('week', '2026-11-02', '2026-11-09'),
    });
    await pumpWithApi(tester, api, const _Leave());
    await tester.tap(find.byKey(const Key('leave')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leave')));
    await tester.pumpAndSettle();
    expect(api.where('GET /views/week/2026-11-02'), hasLength(2));
  });

  testWidgets('a goal is linked from the year of the task', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FakeApi({
      'GET /views/week/2030-12-30': periodJson(
        'week',
        '2030-12-30',
        '2031-01-06',
        tasks: [
          {
            ...taskJson('t1', 'Plan the year'),
            'due_at': DateTime(2031, 1, 2, 12).toUtc().toIso8601String(),
          },
        ],
      ),
      'GET /annual/2031': annualPlanJson(),
    });
    await pumpWithApi(
        tester, api, WeekScreen(initialDate: DateTime(2030, 12, 31)));
    await tester.tap(find.byKey(const Key('task-menu-t1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link to goal'));
    await tester.pumpAndSettle();
    expect(api.where('GET /annual/2031'), hasLength(1));
  });
}
