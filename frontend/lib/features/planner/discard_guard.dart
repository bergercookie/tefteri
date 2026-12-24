/// Keeps typed text in a form pop-up from getting lost by accident.
library;

import 'package:flutter/material.dart';

import '../../core/app_selection.dart';

/// Stops a tap beside the pop-up, Esc and the back button from closing it while it holds
/// changes that are not saved.
///
/// With [dirty], such a close first asks the user; with [busy] (a save is running) it does
/// nothing. A close from the code (`Navigator.pop`, a Cancel or Save button) is not stopped.
class DiscardGuard extends StatelessWidget {
  /// Creates the guard around [child], the pop-up.
  const DiscardGuard(
      {required this.dirty,
      required this.child,
      this.busy = false,
      this.message = 'What you typed is not saved.',
      this.keyPrefix = 'discard',
      super.key});

  /// The form holds changes.
  final bool dirty;

  /// A save is running.
  final bool busy;

  /// What the user loses, for the question.
  final String message;

  /// Starts the keys of the question and its buttons.
  final String keyPrefix;

  /// The pop-up.
  final Widget child;

  Future<void> _ask(BuildContext context) async {
    final navigator = Navigator.of(context);
    final discard = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: Key('$keyPrefix-confirm'),
        title: const Text('Discard your changes?'),
        content: Text(message),
        actions: [
          TextButton(
              key: Key('$keyPrefix-keep'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep editing')),
          FilledButton(
              key: Key('$keyPrefix-yes'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Discard')),
        ],
      ),
    );
    if (discard == true && context.mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: !dirty && !busy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !busy) _ask(context);
        },
        child: child,
      );
}
