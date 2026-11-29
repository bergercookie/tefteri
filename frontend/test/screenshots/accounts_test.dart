@Tags(['screenshots'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/core/auth_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tefteri/core/versions.dart';
import 'package:tefteri/features/admin/admin_settings_screen.dart';
import 'package:tefteri/features/admin/users_screen.dart';
import 'package:tefteri/features/auth/login_screen.dart';
import 'package:tefteri/features/settings/settings_screen.dart';

import 'screenshot_helper.dart';

class _Admin extends AuthController {
  _Admin(super.ref) {
    state = const AuthState(signedIn: true, isAdmin: true);
  }
}

Map<String, Object?> _user(String id, String name,
        {bool admin = false, bool disabled = false, String tz = 'UTC'}) =>
    {
      'id': id,
      'username': name,
      'is_admin': admin,
      'timezone': tz,
      'disabled': disabled,
    };

void main() {
  testWidgets('login screen', (tester) async {
    await pumpScreen(tester, FakeApi({}), const LoginScreen(showServer: false));
    await saveScreenshot('accounts-login');
  });

  testWidgets('admin user management', (tester) async {
    final api = FakeApi({
      'GET /users': [
        _user('u1', 'admin', admin: true, tz: 'Europe/London'),
        _user('u2', 'alex', tz: 'Europe/Athens'),
        _user('u3', 'sam', disabled: true),
      ],
    });
    await pumpScreen(tester, api, const UsersScreen(), overrides: [
      authControllerProvider.overrideWith(_Admin.new),
    ]);
    await saveScreenshot('accounts-users');
  });

  testWidgets('settings page', (tester) async {
    SharedPreferences.setMockInitialValues({'show_versions': true});
    await pumpScreen(
        tester,
        FakeApi({
          'GET /me/android-app': {
            'version': '1.4.0',
            'available': true,
            'release_url':
                'https://github.com/example/tefteri/releases/tag/v1.4.0',
            'obtainium_link': 'obtainium://app/%7B%22id%22%3A%22tefteri%22%7D',
            'qr': [
              '1110111',
              '1010101',
              '1110111',
              '0001000',
              '1110101',
              '1010010',
              '1110111',
            ],
          },
          'GET /me/api-keys': [
            {
              'id': 'k1',
              'name': 'Claude Code',
              'prefix': 'tft_Qz81aB',
              'created_at': '2026-11-02T08:15:00Z',
              'last_used_at': '2026-11-02T08:40:00Z',
            },
          ],
        }),
        const SettingsScreen(),
        overrides: [
          appVersionProvider
              .overrideWith((_) async => const AppVersion('1.4.0', 3)),
          serverVersionProvider.overrideWith((ref, address) async => '1.4.0'),
        ]);
    await saveScreenshot('settings-page');
  });

  testWidgets('admin settings page', (tester) async {
    await pumpScreen(tester, FakeApi({}), const AdminSettingsScreen(),
        overrides: [
          authControllerProvider.overrideWith(_Admin.new),
          appVersionProvider
              .overrideWith((_) async => const AppVersion('1.4.0', 3)),
          serverVersionProvider.overrideWith((ref, address) async => '1.4.0'),
        ]);
    await saveScreenshot('admin-settings-page');
  });
}
