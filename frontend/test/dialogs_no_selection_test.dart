import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every dialog opens with showAppDialog, so that it has no selection',
      () {
    final raw = RegExp(r'\bshowDialog\b');
    final bad = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('core/app_selection.dart') &&
            raw.hasMatch(f.readAsStringSync()))
          f.path,
    ];
    expect(bad, isEmpty);
  });
}
