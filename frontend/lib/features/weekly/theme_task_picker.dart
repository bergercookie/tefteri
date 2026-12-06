/// Takes open tasks of a milestone's theme project into the milestone.
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_error.dart';
import '../../theme/theme.dart';
import 'weekly_api.dart';
import 'weekly_models.dart';
import 'weekly_widgets.dart';

/// An open task of a theme project.
class ThemeTask {
  /// Creates a theme task.
  const ThemeTask({required this.id, required this.title, this.dueDay});

  /// Parses `{"id", "title", "due_day"}`.
  factory ThemeTask.fromJson(Map<String, dynamic> j) => ThemeTask(
        id: j['id'] as String,
        title: j['title'] as String,
        dueDay: j['due_day'] == null
            ? null
            : DateTime.parse(j['due_day'] as String),
      );

  /// Task id.
  final String id;

  /// Title of the task.
  final String title;

  /// The day it is due, or null.
  final DateTime? dueDay;
}

/// A search in the theme project of a milestone, with an Add button per task.
///
/// A task that is added moves into the milestone in the task app. It keeps its
/// title and its due date, and is not part of the plan until it has a day.
class ThemeTaskPicker extends ConsumerStatefulWidget {
  /// Creates the picker.
  const ThemeTaskPicker(
      {required this.project, required this.actions, super.key});

  /// The milestone that takes the tasks. Its theme is the source.
  final WeeklyProject project;

  /// What the picker can ask the screen to do.
  final WeeklyActions actions;

  @override
  ConsumerState<ThemeTaskPicker> createState() => _ThemeTaskPickerState();
}

class _ThemeTaskPickerState extends ConsumerState<ThemeTaskPicker> {
  final _query = TextEditingController();
  Timer? _debounce;
  bool _open = false;
  bool _loading = false;
  String? _error;
  List<ThemeTask> _found = const [];
  String? _adding;
  int _serial = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final serial = ++_serial;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tasks = await ref.read(weeklyApiProvider).themeTasks(
          widget.actions.week, widget.project.id, _query.text.trim());
      // A slower, older answer must not replace a newer one.
      if (!mounted || serial != _serial) return;
      setState(() {
        _found = tasks;
        _loading = false;
      });
    } on DioException catch (e) {
      if (!mounted || serial != _serial) return;
      setState(() {
        _error = apiErrorMessage(e);
        _loading = false;
      });
    }
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _add(ThemeTask task) async {
    if (_adding != null) return;
    setState(() {
      _adding = task.id;
      _error = null;
    });
    final message = await widget.actions.tryRun((api) =>
        api.addExistingTask(widget.actions.week, widget.project.id, task.id));
    if (!mounted) return;
    setState(() {
      _adding = null;
      _error = message;
      if (message == null) {
        _found = [
          for (final t in _found)
            if (t.id != task.id) t
        ];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.project.theme;
    if (theme == null) return const SizedBox.shrink();
    final id = widget.project.id;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final colors = context.tefteri;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: Key('theme-pick-open-$id'),
            onPressed: () {
              setState(() => _open = !_open);
              if (_open) _search();
            },
            icon: Icon(_open ? Icons.expand_less : Icons.playlist_add_outlined,
                size: 18),
            label: Text(
                _open ? 'Close the search' : 'Add tasks from "${theme.name}"'),
          ),
        ),
        if (_open) ...[
          TextField(
            key: Key('theme-pick-field-$id'),
            controller: _query,
            onChanged: _onChanged,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 20),
              hintText: 'Search the open tasks of "${theme.name}"',
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Space.sm),
              child: LinearProgressIndicator(),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text(_error!,
                  key: Key('theme-pick-error-$id'),
                  style: text.bodySmall?.copyWith(color: scheme.error)),
            ),
          if (!_loading && _error == null && _found.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.sm),
              child: Text(
                  _query.text.trim().isEmpty
                      ? 'No open tasks in "${theme.name}".'
                      : 'No open task of "${theme.name}" matches.',
                  key: Key('theme-pick-empty-$id'),
                  style: text.bodySmall),
            ),
          for (final t in _found)
            Container(
              key: Key('theme-pick-$id-${t.id}'),
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.rule))),
              child: Row(
                children: [
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t.title, style: text.bodyMedium),
                          if (t.dueDay != null)
                            Text('Due ${dayLong(t.dueDay!)}',
                                style: text.bodySmall),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  OutlinedButton(
                    key: Key('theme-pick-add-$id-${t.id}'),
                    onPressed: _adding == null ? () => _add(t) : null,
                    child: const Text('Add'),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
