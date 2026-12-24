import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/features/annual_review/annual_review_models.dart';
import 'package:tefteri/features/annual_review/note_editor.dart';

ReviewNote _note(String body) => ReviewNote.fromJson(
    {'id': 'n1', 'body': body, 'updated_at': '2030-12-31T10:00:00Z'});

void main() {
  testWidgets('undo of a deleted note puts its text back in the field',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NoteEditor(
          note: _note('A year of learning.'),
          onSave: (body) async => _note(body),
          onDelete: () async => _note('A year of learning.'),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('note-delete')));
    await tester.pumpAndSettle();
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.persist, isFalse);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('note-field')))
            .controller!
            .text,
        'A year of learning.');
  });
}
