/// Step 3: give the open tasks of the chosen projects a day.
library;

import 'package:flutter/material.dart';

import '../../core/project_chip.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/planning_models.dart';
import '../planner/details_dialogs.dart';
import '../../theme/theme.dart';
import '../projects/work_tag.dart';
import '../week/week_screen.dart';
import 'inline_add_task.dart';
import 'theme_task_picker.dart';
import 'weekly_models.dart';
import 'weekly_widgets.dart';

/// A strip of the seven days with their load, and the tasks of each project
/// with a day picker.
class TasksStep extends ConsumerWidget {
  /// Creates the step.
  const TasksStep({
    required this.state,
    required this.actions,
    required this.onBack,
    required this.onNext,
    super.key,
  });

  /// The loaded week.
  final WeeklyState state;

  /// What the step can ask the screen to do.
  final WeeklyActions actions;

  /// Goes back to choosing projects.
  final VoidCallback onBack;

  /// Goes on to the summary.
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = state.plan;
    final text = Theme.of(context).textTheme;
    if (plan == null || plan.projects.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StepHeading(title: 'Give tasks a day'),
          EmptyState(
            icon: Icons.folder_open_outlined,
            messageKey: const Key('tasks-no-projects'),
            message: 'No milestones this week, so there are no tasks to plan.',
            action: OutlinedButton(
              key: const Key('tasks-choose-milestones'),
              onPressed: onBack,
              child: const Text('Choose milestones'),
            ),
          ),
          StepFooter(
              nextLabel: 'Review the plan', onNext: onNext, onBack: onBack),
        ],
      );
    }
    final locked = plan.committed;
    final days = [
      for (var i = 0; i < 7; i++)
        DateTime(state.weekStart.year, state.weekStart.month,
            state.weekStart.day + i),
    ];
    final events = ref.watch(weekViewProvider(actions.week)).valueOrNull;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const StepHeading(
          title: 'Give every task a day',
          subtitle: 'Tap a day for each task. The day becomes the due date '
              'in your task app. A task without a day is not part of this '
              'week\'s plan.',
        ),
        _WeekStrip(
            days: days,
            plan: plan,
            entries: events?.entries ?? const [],
            today: today),
        const SizedBox(height: Space.lg),
        SpreadRow(
          children: [
            Text(
              '${plan.plannedTasks} of ${plural(plan.openTasks, 'task')} have a day',
              key: const Key('day-progress'),
              style: text.titleSmall,
            ),
            if (plan.unscheduledTasks > 0 && !locked)
              OutlinedButton.icon(
                key: const Key('spread'),
                onPressed: () => actions.run((api) => api.spread(actions.week)),
                icon: const Icon(Icons.auto_awesome_motion_outlined, size: 18),
                label: const Text('Spread the rest evenly'),
              ),
          ],
        ),
        const SizedBox(height: Space.sm),
        for (final p in plan.projects)
          _ProjectTasks(
              project: p,
              days: days,
              today: today,
              locked: locked,
              actions: actions),
        if (plan.projects.any((p) => p.parkedTasks > 0))
          _ParkedSection(plan: plan, locked: locked, actions: actions),
        StepFooter(
          onBack: onBack,
          nextLabel: 'Review the plan',
          onNext: onNext,
          hint: plan.unscheduledTasks > 0
              ? '${plural(plan.unscheduledTasks, 'task')} still without a day.'
              : null,
        ),
      ],
    );
  }
}

class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.days,
    required this.plan,
    required this.entries,
    required this.today,
  });

  final List<DateTime> days;
  final WeeklyPlan plan;
  final List<PlanEntry> entries;
  final DateTime today;

  int _tasks(DateTime d) => plan.projects.fold(
      0,
      (a, p) =>
          a +
          p.activeTasks
              .where((t) => t.plannedDay != null && _same(t.plannedDay!, d))
              .length);

  int _events(DateTime d) => entries.where((e) {
        final s = e.start?.toLocal();
        return s != null && _same(s, d);
      }).length;

  static bool _same(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final colors = context.tefteri;
    final text = Theme.of(context).textTheme;
    return Container(
      key: const Key('week-strip'),
      decoration: BoxDecoration(
        border: Border.all(color: colors.rule),
        borderRadius: BorderRadius.circular(Corner.lg),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Corner.lg),
        child: Row(
          children: [
            for (final d in days)
              Expanded(
                child: Container(
                  key: Key('strip-${dateKey(d)}'),
                  padding: const EdgeInsets.symmetric(vertical: Space.sm),
                  color: _same(d, today)
                      ? colors.today
                      : d.weekday >= 6
                          ? colors.weekend
                          : null,
                  child: Column(
                    children: [
                      Text(dayName(d), style: text.labelMedium),
                      Text('${d.day}', style: text.titleLarge),
                      Text('${_tasks(d)}',
                          key: Key('strip-tasks-${dateKey(d)}'),
                          style: text.labelLarge?.copyWith(color: colors.task)),
                      Text(
                          _events(d) == 0
                              ? ' '
                              : '${_events(d)} ${_events(d) == 1 ? 'event' : 'events'}',
                          key: Key('strip-events-${dateKey(d)}'),
                          style:
                              text.labelSmall?.copyWith(color: colors.event)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProjectTasks extends StatelessWidget {
  const _ProjectTasks({
    required this.project,
    required this.days,
    required this.today,
    required this.locked,
    required this.actions,
  });

  final WeeklyProject project;
  final List<DateTime> days;
  final DateTime today;
  final bool locked;
  final WeeklyActions actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ProjectCard(
      name: project.name,
      color: project.color,
      key: Key('tasks-of-${project.id}'),
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(project.name, style: text.titleMedium)),
                Text(
                  project.openTasks == 0
                      ? (project.parkedTasks > 0 ? 'All set aside' : 'No tasks')
                      : '${project.scheduledTasks} of ${project.openTasks} have a day',
                  key: Key('project-progress-${project.id}'),
                  style: text.bodySmall,
                ),
              ],
            ),
            if (project.doneState != null)
              Text('Done when: ${project.doneState}',
                  key: Key('tasks-done-state-${project.id}'),
                  style: text.bodyMedium),
            const SizedBox(height: Space.sm),
            if (project.openTasks == 0 && project.parkedTasks == 0)
              EmptyState(
                icon: Icons.checklist_outlined,
                messageKey: Key('no-tasks-msg-${project.id}'),
                message: 'No tasks in this milestone yet.',
                action: locked
                    ? null
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: _Adders(project: project, actions: actions),
                      ),
              ),
            for (final t in project.activeTasks)
              _TaskRow(
                  task: t,
                  days: days,
                  today: today,
                  locked: locked,
                  actions: actions),
            if (!(project.openTasks == 0 && project.parkedTasks == 0) &&
                !locked)
              Padding(
                padding: const EdgeInsets.only(top: Space.sm),
                child: _Adders(project: project, actions: actions),
              ),
          ],
        ),
      ),
    );
  }
}

/// The two ways to put a task in a milestone: write a new one, or take one from
/// the theme project.
class _Adders extends StatelessWidget {
  const _Adders({required this.project, required this.actions});

  final WeeklyProject project;
  final WeeklyActions actions;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InlineAddTask(project: project, actions: actions),
          ThemeTaskPicker(project: project, actions: actions),
        ],
      );
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.days,
    required this.today,
    required this.locked,
    required this.actions,
  });

  final WeeklyTask task;
  final List<DateTime> days;
  final DateTime today;
  final bool locked;
  final WeeklyActions actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.tefteri;
    final stale = task.plannedDay == null && task.dueDay != null;
    return Container(
      key: Key('task-${task.id}'),
      padding: const EdgeInsets.symmetric(vertical: Space.sm),
      decoration:
          BoxDecoration(border: Border(top: BorderSide(color: colors.rule))),
      child: SpreadRow(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('task-done-${task.id}'),
                tooltip: 'Mark as done',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.radio_button_unchecked,
                    color: colors.done, semanticLabel: 'Mark as done'),
                onPressed: () => actions
                    .run((api) => api.completeTask(actions.week, task.id)),
              ),
              Flexible(
                  child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 120, maxWidth: 300),
                child: InkWell(
                  key: Key('task-edit-${task.id}'),
                  borderRadius: BorderRadius.circular(Corner.md),
                  onTap: () async {
                    await showTaskDetails(context,
                        taskId: task.id, title: task.title);
                    await actions.run((api) => api.state(actions.week));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(task.title, style: text.bodyMedium),
                        if (stale)
                          Text('Was due ${dayLong(task.dueDay!)}',
                              key: Key('was-due-${task.id}'),
                              style: text.bodySmall),
                      ],
                    ),
                  ),
                ),
              )),
              IconButton(
                key: Key('task-park-${task.id}'),
                tooltip: 'Not this week',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.inventory_2_outlined, size: 20),
                onPressed: locked
                    ? null
                    : () => actions.run(
                        (api) => api.parkTask(actions.week, task.id, true)),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _DayPicker(
                  task: task,
                  days: days,
                  today: today,
                  locked: locked,
                  actions: actions),
            ],
          ),
        ],
      ),
    );
  }
}

/// The tasks the user set aside, in a section that starts closed.
class _ParkedSection extends StatefulWidget {
  const _ParkedSection(
      {required this.plan, required this.locked, required this.actions});

  final WeeklyPlan plan;
  final bool locked;
  final WeeklyActions actions;

  @override
  State<_ParkedSection> createState() => _ParkedSectionState();
}

class _ParkedSectionState extends State<_ParkedSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.tefteri;
    final parked = [
      for (final p in widget.plan.projects)
        for (final t in p.tasks)
          if (t.parked) (p, t),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: Card(
        key: const Key('parked-section'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: const Key('parked-toggle'),
              borderRadius: BorderRadius.circular(Corner.md),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.all(Space.lg),
                child: Row(
                  children: [
                    const Icon(Icons.inventory_2_outlined, size: 20),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Text('Not this week (${parked.length})',
                          style: text.titleMedium),
                    ),
                    Icon(_open ? Icons.expand_less : Icons.expand_more),
                  ],
                ),
              ),
            ),
            if (_open) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                child: Text(
                    'Not committed this week. Tefteri does not give them a day '
                    'and does not count them. Your task app keeps them as '
                    'they are.',
                    style: text.bodySmall),
              ),
              for (final (project, t) in parked)
                Container(
                  key: Key('parked-${t.id}'),
                  margin: const EdgeInsets.symmetric(horizontal: Space.lg),
                  padding: const EdgeInsets.symmetric(vertical: Space.sm),
                  decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: colors.rule))),
                  child: SpreadRow(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            key: Key('parked-edit-${t.id}'),
                            borderRadius: BorderRadius.circular(Corner.sm),
                            onTap: () async {
                              await showTaskDetails(context,
                                  taskId: t.id, title: t.title);
                              await widget.actions
                                  .run((api) => api.state(widget.actions.week));
                            },
                            child: Text(t.title, style: text.bodyMedium),
                          ),
                          Wrap(
                            spacing: Space.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ProjectChip(
                                  name: project.name, color: project.color),
                              if (project.theme != null)
                                WorkTag(projectId: project.theme!.id),
                            ],
                          ),
                        ],
                      ),
                      TextButton(
                        key: Key('task-unpark-${t.id}'),
                        onPressed: widget.locked
                            ? null
                            : () => widget.actions.run((api) =>
                                api.parkTask(widget.actions.week, t.id, false)),
                        child: const Text('Put back'),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: Space.sm),
            ],
          ],
        ),
      ),
    );
  }
}

class _DayPicker extends StatelessWidget {
  const _DayPicker({
    required this.task,
    required this.days,
    required this.today,
    required this.locked,
    required this.actions,
  });

  final WeeklyTask task;
  final List<DateTime> days;
  final DateTime today;
  final bool locked;
  final WeeklyActions actions;

  @override
  Widget build(BuildContext context) {
    final colors = context.tefteri;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final d in days)
          Builder(builder: (context) {
            final selected = task.plannedDay != null &&
                task.plannedDay!.year == d.year &&
                task.plannedDay!.month == d.month &&
                task.plannedDay!.day == d.day;
            final past = d.isBefore(today);
            final enabled = !locked && (!past || selected);
            return Padding(
              padding: const EdgeInsets.only(left: 3),
              child: Semantics(
                button: true,
                selected: selected,
                label: dayLong(d),
                child: Tooltip(
                  message:
                      selected ? '${dayLong(d)} (tap to clear)' : dayLong(d),
                  child: InkWell(
                    key: Key('day-${task.id}-${dateKey(d)}'),
                    borderRadius: BorderRadius.circular(Corner.md),
                    onTap: enabled
                        ? () => actions.setDay(task.id, selected ? null : d)
                        : null,
                    child: Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected ? colors.task : null,
                        borderRadius: BorderRadius.circular(Corner.md),
                        border: Border.all(
                            color: selected ? colors.task : colors.rule),
                      ),
                      child: Text(
                        dayName(d).substring(0, 2),
                        style: text.labelMedium?.copyWith(
                          color: selected
                              ? scheme.onPrimary
                              : enabled
                                  ? scheme.onSurface
                                  : scheme.onSurface.withValues(alpha: 0.35),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }
}
