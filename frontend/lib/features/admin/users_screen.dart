/// Admin screen to manage user accounts.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/app_selection.dart';
import '../../core/shell.dart';
import '../../theme/theme.dart';
import 'user_models.dart';

/// Lists users; lets an admin add, disable, reset and delete them.
class UsersScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const UsersScreen({super.key});

  @override
  ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      if (!mounted) return;
      setState(() => _error = null);
      ref.invalidate(usersProvider);
    } on Object catch (e) {
      if (mounted) setState(() => _error = apiErrorMessage(e));
    }
  }

  Future<void> _toggle(AdminUser u) => _run(() async {
        await ref
            .read(dioProvider)
            .patch<void>('/users/${u.id}', data: {'disabled': !u.disabled});
      });

  Future<void> _add() async {
    final name = await showAppDialog<String>(
      context: context,
      builder: (_) => _AddUserDialog(
        save: (data) => _send(() async {
          await ref.read(dioProvider).post<void>('/users', data: data);
        }),
      ),
    );
    if (name != null) _done('Added $name.');
  }

  Future<void> _reset(AdminUser u) async {
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (_) => _ResetPasswordDialog(
        username: u.username,
        save: (password) => _send(() async {
          await ref
              .read(dioProvider)
              .patch<void>('/users/${u.id}', data: {'password': password});
        }),
      ),
    );
    if (saved == true) _done('Changed the password of ${u.username}.');
  }

  /// Runs a request of a dialog; answers the error message, or null.
  Future<String?> _send(Future<void> Function() request) async {
    try {
      await request();
      return null;
    } on Object catch (e) {
      return apiErrorMessage(e);
    }
  }

  void _done(String message) {
    if (!mounted) return;
    setState(() => _error = null);
    ref.invalidate(usersProvider);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _delete(AdminUser u) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        key: const Key('delete-dialog'),
        title: Text('Delete ${u.username}?'),
        content: const Text(
            'All data of this user is deleted. You cannot undo this.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await ref.read(dioProvider).delete<void>('/users/${u.id}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final users = ref.watch(usersProvider);
    final own = ref.watch(ownUserIdProvider).valueOrNull;
    return AppShell(
      title: 'Users',
      backTo: '/admin',
      body: Column(
        children: [
          if (_error != null)
            ErrorBanner(
              message: _error!,
              onDismiss: () => setState(() => _error = null),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const Key('add-user'),
                onPressed: _add,
                icon: const Icon(Icons.person_add),
                label: const Text('Add user'),
              ),
            ),
          ),
          Expanded(
            child: users.when(
              loading: () => const Loading(),
              error: (e, __) => Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(apiErrorMessage(e)),
                  TextButton(
                    key: const Key('reload-users'),
                    onPressed: () => ref.invalidate(usersProvider),
                    child: const Text('Retry'),
                  ),
                ]),
              ),
              data: (list) => ListView(
                children: [
                  for (final u in list)
                    ListTile(
                      key: Key('user-${u.id}'),
                      title: Text(u.username),
                      // The buttons go below the name: on a phone they would
                      // leave no room for it beside them.
                      subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text([
                              if (u.isAdmin) 'Admin',
                              if (u.disabled) 'Disabled',
                              u.timezone,
                            ].join(' - ')),
                            Wrap(spacing: 4, children: [
                              if (u.id != own)
                                TextButton(
                                  key: Key('toggle-${u.id}'),
                                  onPressed: () => _toggle(u),
                                  child:
                                      Text(u.disabled ? 'Enable' : 'Disable'),
                                ),
                              TextButton(
                                key: Key('reset-${u.id}'),
                                onPressed: () => _reset(u),
                                child: const Text('Reset password'),
                              ),
                              if (u.id != own)
                                IconButton(
                                  key: Key('delete-${u.id}'),
                                  tooltip: 'Delete',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => _delete(u),
                                ),
                            ]),
                          ]),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The busy state and the error of a dialog that saves before it closes.
mixin _Saving<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String? error;

  Future<void> save(Future<String?> Function() request, Object result) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final problem = await request();
    if (!mounted) return;
    if (problem == null) {
      Navigator.of(context).pop(result);
    } else {
      setState(() {
        busy = false;
        error = problem;
      });
    }
  }

  Widget errorText() => error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: Space.md),
          child: Text(error!,
              key: const Key('user-dialog-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        );
}

class _AddUserDialog extends StatefulWidget {
  const _AddUserDialog({required this.save});

  final Future<String?> Function(Map<String, Object?> data) save;

  @override
  State<_AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<_AddUserDialog>
    with _Saving<_AddUserDialog> {
  final _name = TextEditingController();
  final _pass = TextEditingController();
  bool _admin = false;

  @override
  void dispose() {
    _name.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    save(
        () => widget.save({
              'username': name,
              'password': _pass.text,
              'is_admin': _admin,
            }),
        name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add user'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            key: const Key('new-username'),
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Username'),
          ),
          TextField(
            key: const Key('new-password'),
            controller: _pass,
            obscureText: true,
            decoration: const InputDecoration(
                labelText: 'Password', helperText: 'Use 8 or more characters.'),
            onSubmitted: (_) => _submit(),
          ),
          SwitchListTile(
            key: const Key('new-admin'),
            title: const Text('Administrator'),
            value: _admin,
            onChanged: (v) => setState(() => _admin = v),
          ),
          errorText(),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('new-save'),
          onPressed: busy ? null : _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog({required this.username, required this.save});

  final String username;
  final Future<String?> Function(String password) save;

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog>
    with _Saving<_ResetPasswordDialog> {
  final _pass = TextEditingController();

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  void _submit() => save(() => widget.save(_pass.text), true);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Reset password for ${widget.username}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          key: const Key('reset-password'),
          controller: _pass,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(
              labelText: 'New password',
              helperText: 'Use 8 or more characters.'),
          onSubmitted: (_) => _submit(),
        ),
        errorText(),
      ]),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('reset-save'),
          onPressed: busy ? null : _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
