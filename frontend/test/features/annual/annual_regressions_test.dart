import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_api.dart';
import 'annual_fake.dart';

void main() {
  testWidgets('another source year and back keeps the drafts', (tester) async {
    await pumpAnnual(
        tester,
        AnnualServer(year: 2031, state: 'future').routes({
          'GET /annual/2031/suggestions': suggestionsJson(
              year: 2031,
              fromYear: 2030,
              goals: [suggestedGoalJson('o1', 'Read more books')]),
        }),
        year: 2031);
    await tapKey(tester, 'seed-copy-goal-o1');
    await typeKey(tester, 'draft-goal-title-o1', 'Read ten books');
    await typeKey(tester, 'seed-from-year', '2029');
    expect(find.byKey(const Key('draft-goal-o1')), findsNothing);
    await typeKey(tester, 'seed-from-year', '2030');
    expect(find.text('Read ten books'), findsOneWidget);
  });
}
