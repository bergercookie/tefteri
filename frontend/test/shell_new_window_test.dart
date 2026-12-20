import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tefteri/core/auth_controller.dart';
import 'package:tefteri/core/control_key.dart';
import 'package:tefteri/core/open_url.dart';
import 'package:tefteri/core/shell.dart';

class _Auth extends AuthController {
  _Auth(super.ref) {
    state = const AuthState(signedIn: true);
  }
}

void main() {
  late List<Uri> opened;

  Future<GoRouter> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    opened = [];
    viewsOpenInNewWindow = () => true;
    addTearDown(() => viewsOpenInNewWindow = () => false);
    ControlKey.reset();
    final router = GoRouter(initialLocation: '/', routes: [
      ShellRoute(
        builder: (_, __, child) => AppShell(title: 'T', body: child),
        routes: [
          for (final p in ['/', '/week', '/daily'])
            GoRoute(path: p, builder: (_, __) => Text('page $p')),
        ],
      ),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authControllerProvider.overrideWith((ref) => _Auth(ref)),
        openUrlProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('a click on a view in the sidebar opens it here', (tester) async {
    final router = await pump(tester);
    await tester.tap(find.byKey(const Key('nav-/week')));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(router.routeInformationProvider.value.uri.path, '/week');
  });

  testWidgets('Ctrl and a click open the view in a new window', (tester) async {
    final router = await pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.byKey(const Key('nav-/week')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
    expect(opened.single.fragment, '/week');
    expect(router.routeInformationProvider.value.uri.path, '/');
  });
}
