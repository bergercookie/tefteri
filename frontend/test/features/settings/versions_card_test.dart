import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tefteri/core/server_address.dart';
import 'package:tefteri/core/update_check.dart';
import 'package:tefteri/core/versions.dart';
import 'package:tefteri/features/settings/versions_card.dart';

Future<void> _pump(WidgetTester tester,
    {PublishedRelease? latest, List<String>? asked}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(ProviderScope(
    overrides: [
      appVersionProvider
          .overrideWith((_) async => const AppVersion('1.4.0', 2)),
      serverVersionProvider.overrideWith((ref, address) async => '1.3.0'),
      serverAddressProvider
          .overrideWith((_) => ServerAddress('https://t.example')),
      releaseFetcherProvider.overrideWithValue(() async {
        asked?.add('latest');
        return latest ??
            const PublishedRelease(name: '1.4.0', url: '', label: '1.4.0');
      }),
    ],
    child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: VersionsCard()))),
  ));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('the card has no switch for the versions', (tester) async {
    await _pump(tester);
    // The versions are in the admin settings, not here.
    expect(find.byKey(const Key('show-versions-switch')), findsNothing);
    expect(find.byKey(const Key('backend-version')), findsNothing);
    expect(find.byKey(const Key('app-version')), findsNothing);
    expect(find.text('Show versions'), findsNothing);
    expect(find.byKey(const Key('check-updates')), findsOneWidget);
  });

  testWidgets('the update check asks for the latest release', (tester) async {
    final asked = <String>[];
    await _pump(tester,
        asked: asked,
        latest:
            const PublishedRelease(name: '1.5.0', url: 'u', label: '1.5.0'));
    // There is one way to check: the old choice of a Nightly channel is gone.
    expect(find.text('Nightly'), findsNothing);
    expect(find.byKey(const Key('update-channel')), findsNothing);
    await tester.tap(find.byKey(const Key('check-updates')));
    await tester.pumpAndSettle();
    expect(asked, ['latest']);
    expect(find.text('A newer version is available: 1.5.0.'), findsOneWidget);
    expect(find.byKey(const Key('update-open')), findsOneWidget);
  });

  testWidgets('up to date says so', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('check-updates')));
    await tester.pumpAndSettle();
    expect(find.text('You have the latest version (1.4.0).'), findsOneWidget);
  });

  test('only Android and Linux get the card', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(isInstalledClient, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(isInstalledClient, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(isInstalledClient, isFalse);
  });
}
