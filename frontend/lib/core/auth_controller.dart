/// Sign-in state and actions.
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'reminder_sync.dart';

const _adminKey = 'session_is_admin';

/// The message after the server ended the session.
const sessionEndedMessage = 'Your session ended. Sign in again.';

/// Whether the user is signed in, plus the last error message.
@immutable
class AuthState {
  /// Creates a state.
  const AuthState({
    this.signedIn = false,
    this.error,
    this.isAdmin = false,
    this.restoring = false,
  });

  /// True after a successful login.
  final bool signedIn;

  /// True while the app checks for a session from an earlier visit.
  final bool restoring;

  /// True when the signed-in user is an administrator.
  final bool isAdmin;

  /// Human-readable error from the last attempt, if any.
  final String? error;
}

/// Controller for login and logout.
class AuthController extends StateNotifier<AuthState> {
  /// Creates a controller using [_ref] for the API client.
  AuthController(this._ref, [super.initial = const AuthState()]);

  final Ref _ref;

  /// Signs in with [username] and [password]. With [remember] the server keeps
  /// the session for 30 days instead of 8 hours.
  Future<void> login(String username, String password,
      {bool remember = false}) async {
    try {
      final r = await _ref.read(dioProvider).post<Map<String, dynamic>>(
        '/auth/login',
        data: {
          'username': username,
          'password': password,
          'remember': remember,
        },
      );
      await _ref
          .read(tokenStoreProvider.notifier)
          .set(r.data!['token'] as String);
      final admin = await _loadIsAdmin();
      await _rememberAdmin(admin);
      state = AuthState(signedIn: true, isAdmin: admin);
    } on DioException catch (e) {
      final detail = (e.response?.data is Map)
          ? (e.response!.data as Map)['detail']?.toString()
          : null;
      state = AuthState(error: detail ?? 'Cannot reach the server');
    }
  }

  /// Resumes an earlier session. On the web the server's HttpOnly session
  /// cookie survives a page reload; the other clients send the token that
  /// they saved on the device. When the server accepts the session, the user
  /// stays signed in.
  ///
  /// When the server refuses it (it expired), the saved token is dropped and
  /// the user signs in again. When the server cannot be reached, a saved token
  /// is kept and the user stays signed in: coming back to the app on a bad
  /// connection must not sign anyone out. The screens then show their own
  /// "cannot reach the server" message, with a way to try again.
  Future<void> restore() async {
    final saved = _ref.read(tokenStoreProvider);
    state = const AuthState(restoring: true);
    try {
      final r =
          await _ref.read(dioProvider).get<Map<String, dynamic>>('/auth/me');
      final admin = r.data?['is_admin'] == true;
      await _rememberAdmin(admin);
      state = AuthState(signedIn: true, isAdmin: admin);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final refused = status == 401 || status == 403;
      if (saved != null && !refused) {
        state = AuthState(signedIn: true, isAdmin: await _rememberedAdmin());
        return;
      }
      if (refused) await _ref.read(tokenStoreProvider.notifier).set(null);
      // The web client keeps no token: without a word, an unreachable server
      // would look like a session that ended.
      final silent = refused || _ref.read(tokenStoreProvider.notifier).persist;
      state = AuthState(
          error:
              silent || e.response != null ? null : 'Cannot reach the server');
    }
  }

  /// Kept with a saved token, so that a start without a connection still knows
  /// an administrator.
  Future<void> _rememberAdmin(bool admin) async {
    if (!_ref.read(tokenStoreProvider.notifier).persist) return;
    await (await SharedPreferences.getInstance()).setBool(_adminKey, admin);
  }

  Future<bool> _rememberedAdmin() async {
    if (!_ref.read(tokenStoreProvider.notifier).persist) return false;
    return (await SharedPreferences.getInstance()).getBool(_adminKey) ?? false;
  }

  /// Called when the server refuses the session: shows the sign-in screen.
  Future<void> expire() async {
    if (!state.signedIn) return;
    await _end(const AuthState(error: sessionEndedMessage));
  }

  Future<void> _end(AuthState next) async {
    final reminders = _ref.read(reminderSyncProvider);
    await _ref.read(tokenStoreProvider.notifier).set(null);
    // Without a token the phone cancels the reminders of this user. A failure
    // must not keep the user signed in.
    unawaited(reminders.sync().catchError((Object _) {}));
    if (mounted) state = next;
  }

  /// Reads the current user; a failure counts as "not an administrator".
  Future<bool> _loadIsAdmin() async {
    try {
      final r =
          await _ref.read(dioProvider).get<Map<String, dynamic>>('/auth/me');
      return r.data?['is_admin'] == true;
    } on DioException {
      return false;
    }
  }

  /// Signs out and forgets the token.
  Future<void> logout() async {
    try {
      await _ref.read(dioProvider).post<void>('/auth/logout');
    } on DioException {
      // Token is dropped locally regardless.
    }
    await _end(const AuthState());
  }
}

/// The state that the auth controller starts in.
final initialAuthProvider = Provider<AuthState>((_) => const AuthState());

/// Provides the auth controller.
final authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) {
  final controller = AuthController(ref, ref.read(initialAuthProvider));
  ref.listen(sessionExpiredProvider, (_, __) => controller.expire());
  return controller;
});
