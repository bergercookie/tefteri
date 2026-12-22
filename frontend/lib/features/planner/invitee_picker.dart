/// Choosing the people to invite to an event, in the New event and the Event
/// pop-ups.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_error.dart';
import '../../core/app_selection.dart';
import '../../core/planning_api.dart';
import '../../theme/theme.dart';
import '../settings/planner_settings_card.dart';

/// Who the user invites to one event: ticked standard invitees, and people that
/// were typed for this event only.
class InviteeSelection extends ChangeNotifier {
  /// The standard invitees that are ticked.
  final Set<String> invited = {};

  /// People typed for this event only, in the order typed.
  final List<String> custom = [];

  /// The field for a new address.
  final field = TextEditingController();

  /// Creates the selection. A change of the typed text tells the listeners, so
  /// that a pop-up can allow Save while an address is typed.
  InviteeSelection() {
    field.addListener(notifyListeners);
  }

  /// What is wrong with the typed address, or null.
  String? problem;

  /// How many people get an invitation.
  int get count => invited.length + custom.length;

  /// Ticks or unticks a standard invitee.
  void tick(String address, {required bool on}) {
    on ? invited.add(address) : invited.remove(address);
    notifyListeners();
  }

  /// Takes a typed person out again.
  void removeCustom(String address) {
    custom.remove(address);
    notifyListeners();
  }

  /// Clears the message about the typed address.
  void clearProblem() {
    if (problem == null) return;
    problem = null;
    notifyListeners();
  }

  /// Adds the typed address to this event, or ticks the standard invitee that
  /// has it. It does not save anything to the settings.
  void addTyped(List<String> standard) {
    final text = field.text.trim();
    if (text.isEmpty) return;
    if (!isEmailAddress(text)) {
      problem = 'Type an e-mail address, such as sam@example.com';
      notifyListeners();
      return;
    }
    problem = null;
    field.clear();
    final lower = text.toLowerCase();
    final match = standard.where((a) => a.toLowerCase() == lower).toList();
    if (match.isNotEmpty) {
      invited.add(match.first);
    } else if (!custom.any((a) => a.toLowerCase() == lower)) {
      custom.add(text);
    }
    notifyListeners();
  }

  /// Every address to invite: the ticked standard ones, then the typed ones.
  List<String> attendees(List<String> standard) => [
        for (final a in standard)
          if (invited.contains(a)) a,
        ...custom,
      ];

  /// The typed people that are not standard invitees yet.
  List<String> notStandard(List<String> standard) {
    final known = {for (final a in standard) a.toLowerCase()};
    return [
      for (final a in custom)
        if (!known.contains(a.toLowerCase())) a,
    ];
  }

  @override
  void dispose() {
    field.removeListener(notifyListeners);
    field.dispose();
    super.dispose();
  }
}

/// The list Invite: a tick box for each standard invitee, the people typed for
/// this event, and a field to invite someone else. Tab moves to a box and Space
/// ticks it.
class InviteePicker extends ConsumerWidget {
  /// Creates the list. [keyPrefix] starts the key of each part.
  const InviteePicker(
      {required this.selection,
      required this.busy,
      required this.keyPrefix,
      this.note,
      super.key});

  /// What is ticked and typed.
  final InviteeSelection selection;

  /// A save is running: nothing can change.
  final bool busy;

  /// Starts the keys, for example `new-event`.
  final String keyPrefix;

  /// A line under the field, or null.
  final String? note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final people = ref.watch(userSettingsProvider).valueOrNull?.eventInvitees ??
        const <String>[];
    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.only(top: Space.md),
        child: Column(
          key: Key('$keyPrefix-invitees'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Invite', style: text.labelLarge),
            if (people.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(
                  'No standard invitees yet. Add the people that you often '
                  'invite in Settings.',
                  key: Key('$keyPrefix-no-invitees'),
                  style: text.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              )
            else
              for (final a in people)
                CheckboxListTile(
                  key: Key('$keyPrefix-invitee-$a'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(a),
                  value: selection.invited.contains(a),
                  onChanged:
                      busy ? null : (v) => selection.tick(a, on: v == true),
                ),
            for (final a in selection.custom)
              CheckboxListTile(
                key: Key('$keyPrefix-custom-$a'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(a),
                subtitle: const Text('Only for this event'),
                value: true,
                onChanged: busy ? null : (_) => selection.removeCustom(a),
              ),
            TextField(
              key: Key('$keyPrefix-custom-field'),
              controller: selection.field,
              enabled: !busy,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                isDense: true,
                labelText: 'Invite someone else',
                hintText: 'sam@example.com',
                errorText: selection.problem,
                suffixIcon: IconButton(
                  key: Key('$keyPrefix-custom-add'),
                  tooltip: 'Add to this event',
                  icon: const Icon(Icons.add),
                  onPressed: busy ? null : () => selection.addTyped(people),
                ),
              ),
              onChanged: (_) => selection.clearProblem(),
              onSubmitted: (_) => selection.addTyped(people),
            ),
            if (selection.count > 0)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(
                  selection.count == 1
                      ? 'The calendar app sends an invitation to 1 person.'
                      : 'The calendar app sends an invitation to '
                          '${selection.count} people.',
                  key: Key('$keyPrefix-invite-note'),
                  style: text.bodySmall,
                ),
              ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(note!, style: text.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}

/// Asks whether to keep the people that were typed for one event in the
/// standard invitees. Nothing is saved unless the user says so.
Future<void> offerToSaveInvitees(BuildContext context,
    ProviderContainer container, List<String> addresses) async {
  if (addresses.isEmpty) return;
  final chosen = await showAppDialog<List<String>>(
    context: context,
    builder: (_) => _SaveInviteesDialog(addresses: addresses),
  );
  if (chosen == null || chosen.isEmpty) return;
  final api = container.read(planningApiProvider);
  try {
    final current = (await api.settings()).eventInvitees;
    await api.updateSettings(eventInvitees: [...current, ...chosen]);
  } on Object catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          key: const Key('save-invitees-failed'),
          content: Text(apiErrorMessage(e))));
    }
    return;
  } finally {
    container.invalidate(userSettingsProvider);
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        key: const Key('save-invitees-saved'),
        content: Text(chosen.length == 1
            ? '${chosen.single} is a standard invitee now.'
            : '${chosen.length} people are standard invitees now.')));
  }
}

class _SaveInviteesDialog extends StatefulWidget {
  const _SaveInviteesDialog({required this.addresses});

  final List<String> addresses;

  @override
  State<_SaveInviteesDialog> createState() => _SaveInviteesDialogState();
}

class _SaveInviteesDialogState extends State<_SaveInviteesDialog> {
  late final Set<String> _keep = {...widget.addresses};

  @override
  Widget build(BuildContext context) {
    final many = widget.addresses.length > 1;
    // Text in a dialog that a click closes is not selectable: with the app-wide
    // selection area, closing it could turn the page gray in the browser.
    return SelectionContainer.disabled(
        child: AlertDialog(
      key: const Key('save-invitees-dialog'),
      title: Text(many ? 'Save these people?' : 'Save this person?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(many
              ? 'You invited them to the event. Save them as standard '
                  'invitees to tick them in the next event.'
              : 'You invited this person to the event. Save them as a '
                  'standard invitee to tick them in the next event.'),
          for (final a in widget.addresses)
            CheckboxListTile(
              key: Key('save-invitee-$a'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(a),
              value: _keep.contains(a),
              onChanged: (v) =>
                  setState(() => v == true ? _keep.add(a) : _keep.remove(a)),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('save-invitees-no'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Not now'),
        ),
        FilledButton(
          key: const Key('save-invitees-yes'),
          onPressed: _keep.isEmpty
              ? null
              : () => Navigator.of(context).pop([
                    for (final a in widget.addresses)
                      if (_keep.contains(a)) a
                  ]),
          child: const Text('Save'),
        ),
      ],
    ));
  }
}
