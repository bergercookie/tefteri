import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tefteri/features/month/month_screen.dart';
import 'package:tefteri/features/month/review_screen.dart';
import 'package:tefteri/features/month/theme_decision_card.dart';

import '../../support/fake_api.dart';
import 'month_fake.dart';

Future<void> _pump(WidgetTester tester, MonthFakeApi api,
    [Widget? home]) async {
  SharedPreferences.setMockInitialValues({});
  await pumpWithApi(
      tester, api, home ?? MonthScreen(initialDate: DateTime(2030, 3, 10)));
}

String _text(WidgetTester tester, String key) => tester
    .widget<EditableText>(find.descendant(
        of: find.byKey(Key(key)), matching: find.byType(EditableText)))
    .controller
    .text;

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

/// Shows [child], or nothing, inside one provider scope, as a page change does.
class _Leave extends StatefulWidget {
  const _Leave(this.child);

  final Widget child;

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
        Expanded(child: _shown ? widget.child : const SizedBox()),
      ]);
}

void main() {
  testWidgets('the month page shows the completed work of the month',
      (tester) async {
    await _pump(tester, MonthFakeApi());
    expect(find.byKey(const Key('categories-card')), findsOneWidget);
  });

  testWidgets('a cancelled target change keeps its Apply button',
      (tester) async {
    final api = MonthFakeApi();
    await _pump(tester, api);
    await tester.enterText(find.byKey(const Key('target-p1')), '4');
    await tester.pumpAndSettle();
    await _tap(tester, 'apply-target-changes');
    await _tap(tester, 'focus-change-cancel');
    expect(_text(tester, 'target-p1'), '4');
    expect(find.byKey(const Key('apply-target-changes')), findsOneWidget);
  });

  testWidgets('undo of a target change shows the old target', (tester) async {
    final api = MonthFakeApi();
    await _pump(tester, api);
    await tester.enterText(find.byKey(const Key('target-p1')), '4');
    await tester.pumpAndSettle();
    await _tap(tester, 'apply-target-changes');
    await _tap(tester, 'focus-change-confirm');
    final bar =
        tester.widget<SnackBar>(find.byKey(const Key('focus-undo-snackbar')));
    expect(bar.persist, isFalse);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(_text(tester, 'target-p1'), '3');
  });

  testWidgets('the month is read again when the page is opened again',
      (tester) async {
    final api = MonthFakeApi();
    await _pump(
        tester, api, _Leave(MonthScreen(initialDate: DateTime(2030, 3, 10))));
    await _tap(tester, 'leave');
    await _tap(tester, 'leave');
    expect(api.where('GET /monthly/2030-03'), hasLength(2));
  });

  testWidgets('a swap takes only the theme chosen last', (tester) async {
    final api = MonthFakeApi();
    await _pump(tester, api);
    await _tap(tester, 'swap-theme-p1');
    await _tap(tester, 'theme-option-p2');
    await _tap(tester, 'theme-option-p3');
    await _tap(tester, 'theme-picker-done');
    expect(
        (api.where('POST /monthly/2030-03/changes').single.data
            as Map)['in_project_id'],
        'p3');
  });

  testWidgets(
      'a value with a comma counts, text that is no number blocks the '
      'finish, and leaving the review keeps the text', (tester) async {
    final api = MonthFakeApi();
    await _pump(tester, api, const _Leave(MonthReviewScreen(month: '2030-03')));
    final field = find.byKey(const Key('manual-value-kr1'));
    await tester.enterText(field, '1,5');
    await tester.pumpAndSettle();
    expect(find.textContaining('Latest 1.5'), findsOneWidget);
    await tester.enterText(field, '1,5x');
    await tester.pumpAndSettle();
    await _tap(tester, 'leave');
    await _tap(tester, 'leave');
    expect(_text(tester, 'manual-value-kr1'), '1,5x');
    await _tap(tester, 'save-month-review');
    expect(find.byKey(const Key('review-save-error')), findsOneWidget);
    expect(api.where('POST /monthly/2030-03/review'), isEmpty);
  });

  testWidgets('replace says why when the themes cannot be read',
      (tester) async {
    final api = MonthFakeApi();
    api.routes['GET /monthly/2030-03/themes'] =
        const ApiFailure(502, 'The task app did not answer.', 'unavailable');
    await pumpWithApi(
      tester,
      api,
      Material(
        child: ThemeDecisionCard(
          month: '2030-03',
          theme: monthlyReviewThemeJson(projectId: 'p1', name: 'Open source'),
          initialDecision: 'later',
          onChanged: (_, {replacementProjectId}) {},
        ),
      ),
    );
    await _tap(tester, 'decision-p1-replace');
    expect(find.byKey(const Key('decision-error-p1')), findsOneWidget);
  });
}
