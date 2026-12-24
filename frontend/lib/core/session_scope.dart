/// One set of providers for each session.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api_client.dart';
import 'auth_controller.dart';
import 'server_address.dart';

/// The providers for the session after [old] ended: they keep the server
/// address and the message of the sign-in screen, and nothing else.
ProviderContainer renewSession(ProviderContainer old,
    {List<Override> overrides = const []}) {
  final server = old.read(serverAddressProvider);
  final persist = old.read(tokenStoreProvider.notifier).persist;
  return ProviderContainer(overrides: [
    serverAddressProvider.overrideWith((_) => ServerAddress(server)),
    tokenStoreProvider.overrideWith((_) => TokenStore(null, persist)),
    initialAuthProvider.overrideWithValue(old.read(authControllerProvider)),
    ...overrides,
  ]);
}

/// Gives [child] the providers of [container], and new ones after a sign out.
/// The next user must never see what the one before loaded.
class SessionScope extends StatefulWidget {
  /// Creates the scope.
  const SessionScope({
    required this.container,
    required this.child,
    this.renew = renewSession,
    super.key,
  });

  /// The providers of the first session.
  final ProviderContainer container;

  /// Makes the providers of the next session.
  final ProviderContainer Function(ProviderContainer old) renew;

  /// The app.
  final Widget child;

  @override
  State<SessionScope> createState() => _SessionScopeState();
}

class _SessionScopeState extends State<SessionScope> {
  late ProviderContainer _container;
  int _session = 0;

  @override
  void initState() {
    super.initState();
    _use(widget.container);
  }

  void _use(ProviderContainer container) {
    _container = container;
    container.listen<bool>(
      authControllerProvider.select((s) => s.signedIn),
      (was, now) {
        if (was == true && !now) scheduleMicrotask(_next);
      },
    );
  }

  void _next() {
    if (!mounted) return;
    final old = _container;
    setState(() {
      _session++;
      _use(widget.renew(old));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    _container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UncontrolledProviderScope(
        key: ValueKey(_session),
        container: _container,
        child: widget.child,
      );
}
