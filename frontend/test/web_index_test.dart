import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the Tab handler of the login form is registered before Flutter', () {
    final page = File('web/index.html').readAsStringSync();
    final handler = page.indexOf("window.addEventListener('keydown'");
    expect(handler, greaterThan(0));
    expect(handler, lessThan(page.indexOf('flutter_bootstrap.js" async')));
    // The inputs that it moves between.
    expect(page, contains("'username'"));
    expect(page, contains("'current-password'"));
  });
}
