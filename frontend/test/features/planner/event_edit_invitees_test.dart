import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_api.dart';
import 'planner_helpers.dart';

const _invitees = ['sam@example.com', 'kim@example.org'];

FakeApi _api({bool readOnly = false}) => plannerApi(calendar: [
      calItem('entry', 'e1', 'Team standup',
          start: DateTime(2026, 11, 3, 9),
          end: DateTime(2026, 11, 3, 9, 30),
          readOnly: readOnly),
    ], extra: {
      'GET /me/settings': {
        'random_time_on_date_drop': false,
        'default_event_container_id': null,
        'event_invitees': _invitees,
      },
      'PATCH /me/settings': {
        'random_time_on_date_drop': false,
        'default_event_container_id': null,
        'event_invitees': [..._invitees, 'new@example.com'],
      },
      'PATCH /calendar/entries/e1': {
        'id': 'e1',
        'connection_id': 'c1',
        'title': 'Team standup',
        'start': '2026-11-03T09:00:00Z',
        'end': '2026-11-03T09:30:00Z',
        'all_day': false,
        'sync_state': 'synced',
      },
    });

Future<FakeApi> _open(WidgetTester tester, {bool readOnly = false}) async {
  final api = _api(readOnly: readOnly);
  await pumpPlanner(tester, api);
  await tester.tap(find.byKey(const Key('block-entry-e1')));
  await settle(tester);
  expect(find.byKey(const Key('event-details')), findsOneWidget);
  return api;
}

bool _canSave(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.byKey(const Key('event-edit-save')))
        .onPressed !=
    null;

Future<void> _tapVisible(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
}

void main() {
  testWidgets('the edit pop-up lists the standard invitees, nobody ticked',
      (tester) async {
    await _open(tester);
    for (final a in _invitees) {
      final box = tester
          .widget<CheckboxListTile>(find.byKey(Key('event-edit-invitee-$a')));
      expect(box.value, isFalse);
    }
    // Nothing changed: Save is off.
    expect(_canSave(tester), isFalse);
  });

  testWidgets('a ticked standard invitee is invited and nothing else changes',
      (tester) async {
    final api = await _open(tester);
    await _tapVisible(tester, 'event-edit-invitee-kim@example.org');
    expect(_canSave(tester), isTrue);
    await _tapVisible(tester, 'event-edit-save');
    await settle(tester);
    expect(api.where('PATCH /calendar/entries/e1').single.data, {
      'attendees': ['kim@example.org']
    });
    // The person is a standard invitee already: no question.
    expect(find.byKey(const Key('save-invitees-dialog')), findsNothing);
  });

  testWidgets('a new person is invited, then the app asks to save them',
      (tester) async {
    final api = await _open(tester);
    final field = find.byKey(const Key('event-edit-custom-field'));
    await tester.ensureVisible(field);
    await tester.enterText(field, 'new@example.com');
    await tester.pump();
    // An address that is typed is a change, also before it is added.
    expect(_canSave(tester), isTrue);
    await _tapVisible(tester, 'event-edit-save');
    await settle(tester);
    expect(api.where('PATCH /calendar/entries/e1').single.data, {
      'attendees': ['new@example.com']
    });
    expect(find.byKey(const Key('save-invitees-dialog')), findsOneWidget);
    expect(api.where('PATCH /me/settings'), isEmpty);
    await tester.tap(find.byKey(const Key('save-invitees-yes')));
    await settle(tester);
    expect(api.where('PATCH /me/settings').single.data, {
      'event_invitees': [..._invitees, 'new@example.com']
    });
  });

  testWidgets('a read-only event has no list of people to invite',
      (tester) async {
    await _open(tester, readOnly: true);
    expect(find.byKey(const Key('event-edit-invitees')), findsNothing);
  });
}
