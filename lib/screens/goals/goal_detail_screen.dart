import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/enums.dart';
import '../../core/ui_feedback.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../utils/date_utils.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_picker.dart';
import '../../widgets/memo_refresh_indicator.dart';
import '../tasks/tasks_screen.dart';
import 'goal_components.dart';

class GoalDetailScreen extends ConsumerWidget {
  const GoalDetailScreen({super.key, required this.goalId});

  final String goalId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(goalDetailProvider(goalId));
    final goal = detailAsync.valueOrNull?.goal;

    return Scaffold(
      appBar: MemoAppBar(
        title: const Text('目标详情'),
        actions: [
          if (goal != null && !detailAsync.hasError) ...[
            TextButton(
              onPressed: () => context.push('/goals/$goalId/edit'),
              child: const Text('编辑'),
            ),
            MemoAppBar.action(
              icon: CupertinoIcons.trash,
              tooltip: '删除目标',
              onPressed: () => _confirmDelete(context, ref, goal.name),
            ),
          ],
        ],
      ),
      body: MemoRefreshIndicator(
        action: '刷新目标详情',
        onRefresh: () async {
          await Future.wait<Object>([
            ref.refresh(goalDetailProvider(goalId).future),
            if (goal != null) ref.refresh(goalTasksProvider(goalId).future),
          ]);
        },
        child: detailAsync.whenStable(
          keepDataOnError: true,
          onRetry: () => ref.invalidate(goalDetailProvider(goalId)),
          data: (data) {
            if (goal == null) {
              return const MemoRefreshBody(child: Center(child: Text('目标不存在')));
            }
            final colors = Theme.of(context).colorScheme;
            final canFinish =
                goal.status == GoalStatus.inProgress &&
                data.phases.isNotEmpty &&
                data.progress == 100;
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                GoalSummary(
                  goal: goal,
                  progress: data.progress,
                  phaseCount: data.phases.length,
                  completedPhaseCount: data.phases
                      .where((p) => p.completed)
                      .length,
                  habitCount: data.habits.length,
                  onFinish: canFinish
                      ? () => _finishGoal(context, ref, goal)
                      : null,
                ),
                _SectionHeader(
                  title: '阶段',
                  onAdd: () => _editPhase(context, ref),
                ),
                _SectionItems(
                  empty: '暂无阶段',
                  children: [
                    for (final phase in data.phases)
                      _PhaseTile(
                        phase: phase,
                        onEdit: () => _editPhase(context, ref, phase),
                        onToggle: () => _togglePhase(context, ref, phase),
                        onDelete: () => _deletePhase(context, ref, phase),
                      ),
                  ],
                ),
                _SectionHeader(
                  title: '习惯',
                  onAdd: () => _editHabit(context, ref),
                ),
                _SectionItems(
                  empty: '暂无习惯',
                  children: [
                    for (final habit in data.habits)
                      ListTile(
                        leading: Icon(
                          habit.paused
                              ? CupertinoIcons.pause_circle
                              : CupertinoIcons.repeat,
                          color: habit.paused
                              ? colors.onSurfaceVariant
                              : colors.primary,
                          size: 22,
                        ),
                        title: Text(habit.title),
                        subtitle: Text(
                          '${habit.paused ? "已暂停 · " : ""}${habitFrequency(habit)}',
                        ),
                        onTap: () => _editHabit(context, ref, habit),
                        trailing: _ManageButton(
                          name: habit.title,
                          actions: [
                            _Action.editHabit,
                            habit.paused ? _Action.resume : _Action.pause,
                            _Action.checkIn,
                            _Action.deleteHabit,
                          ],
                          onSelected: (action) =>
                              _habitAction(context, ref, goal, habit, action),
                        ),
                      ),
                  ],
                ),
                _SectionHeader(
                  title: '关联待办',
                  onAdd: () =>
                      showTaskForm(context, ref, initialGoalId: goalId),
                ),
                ref
                    .watch(goalTasksProvider(goalId))
                    .whenStable(
                      keepDataOnError: true,
                      onRetry: () => ref.invalidate(goalTasksProvider(goalId)),
                      data: (tasks) => _SectionItems(
                        empty: '暂无关联待办',
                        children: [
                          for (final task in tasks)
                            ListTile(
                              leading: Icon(
                                task.completed
                                    ? CupertinoIcons.checkmark_circle
                                    : CupertinoIcons.circle,
                                size: 22,
                                color: task.completed
                                    ? colors.primary
                                    : colors.outline,
                              ),
                              title: Text(task.title),
                              subtitle: task.completed
                                  ? const Text('已完成')
                                  : task.dueDate == null
                                  ? null
                                  : Text(
                                      '${DateUtilsHelper.formatDisplay(task.dueDate, omitCurrentYear: true)}截止',
                                    ),
                              onTap: () => editTaskById(context, ref, task.id),
                              trailing: const Icon(
                                CupertinoIcons.chevron_right,
                                size: 16,
                              ),
                            ),
                        ],
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _togglePhase(
    BuildContext context,
    WidgetRef ref,
    Phase phase,
  ) async {
    final updated = await _runMutation(
      context,
      action: '更新阶段',
      mutation: () => ref
          .read(goalRepositoryProvider)
          .updatePhase(phase.copyWith(completed: !phase.completed)),
    );
    if (updated && context.mounted) {
      refreshAfterMutationDeferred(ref, goalId: goalId);
    }
  }

  Future<bool> _confirmRemoval(
    BuildContext context,
    String title,
    String warning,
  ) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(warning),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _deletePhase(
    BuildContext context,
    WidgetRef ref,
    Phase phase,
  ) async {
    final confirmed = await _confirmRemoval(
      context,
      '删除阶段',
      '「${phase.name}」将被永久删除，此操作不可撤销。',
    );
    if (!confirmed || !context.mounted) return;
    final deleted = await _runMutation(
      context,
      action: '删除阶段',
      mutation: () => ref.read(goalRepositoryProvider).deletePhase(phase.id),
    );
    if (deleted && context.mounted) {
      refreshAfterMutationDeferred(ref, goalId: goalId);
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    String name,
  ) async {
    final ok = await _confirmRemoval(
      context,
      '删除目标',
      '「$name」和关联习惯将移至回收站，保留 30 天。',
    );
    if (ok) {
      if (!context.mounted) return;
      final deleted = await _runMutation(
        context,
        action: '删除目标',
        mutation: () => ref.read(goalRepositoryProvider).deleteGoal(goalId),
      );
      if (!deleted) return;
      if (!context.mounted) return;
      refreshAfterMutation(ref, goalId: goalId);
      context.pop();
    }
  }

  Future<void> _finishGoal(
    BuildContext context,
    WidgetRef ref,
    Goal goal,
  ) async {
    final changed = await _runMutation(
      context,
      action: '完成目标',
      mutation: () => ref
          .read(goalRepositoryProvider)
          .updateGoal(goal.copyWith(status: GoalStatus.completed)),
    );
    if (changed && context.mounted) refreshAfterMutation(ref, goalId: goalId);
  }

  Future<void> _editPhase(
    BuildContext context,
    WidgetRef ref, [
    Phase? phase,
  ]) async {
    final draft = await showModalBottomSheet<PhaseDraft>(
      context: context,
      useSafeArea: true,
      showDragHandle: false,
      isScrollControlled: true,
      builder: (_) => PhaseEditor(original: phase),
    );
    if (!context.mounted || draft == null) return;
    final repo = ref.read(goalRepositoryProvider);
    final changed = await _runMutation(
      context,
      action: '保存阶段',
      mutation: () async {
        if (phase == null) {
          await repo.createPhase(
            goalId: goalId,
            name: draft.name,
            startDate: draft.start,
            endDate: draft.end,
          );
        } else {
          await repo.updatePhase(
            phase.copyWith(
              name: draft.name,
              startDate: draft.start,
              endDate: draft.end,
              clearStartDate: draft.start == null,
              clearEndDate: draft.end == null,
            ),
          );
        }
      },
    );
    if (changed && context.mounted) refreshAfterMutation(ref, goalId: goalId);
  }

  Future<void> _editHabit(
    BuildContext context,
    WidgetRef ref, [
    HabitTask? habit,
  ]) async {
    final draft = await showModalBottomSheet<HabitDraft>(
      context: context,
      useSafeArea: true,
      showDragHandle: false,
      isScrollControlled: true,
      builder: (_) => HabitEditor(original: habit),
    );
    if (!context.mounted || draft == null) return;
    final repo = ref.read(habitRepositoryProvider);
    final changed = await _runMutation(
      context,
      action: '保存习惯',
      mutation: () async {
        if (habit == null) {
          await repo.createHabit(
            goalId: goalId,
            title: draft.title,
            type: draft.type,
            weekdays: draft.weekdays,
          );
        } else {
          await repo.updateHabit(
            habit.copyWith(
              title: draft.title,
              type: draft.type,
              weekdays: draft.weekdays,
            ),
          );
        }
      },
    );
    if (changed && context.mounted) refreshAfterMutation(ref, goalId: goalId);
  }

  Future<void> _habitAction(
    BuildContext context,
    WidgetRef ref,
    Goal goal,
    HabitTask habit,
    _Action action,
  ) async {
    final repo = ref.read(habitRepositoryProvider);
    if (action == _Action.editHabit) return _editHabit(context, ref, habit);
    if (action == _Action.checkIn) {
      final created = DateUtils.dateOnly(
        DateTime.fromMillisecondsSinceEpoch(habit.createdAt),
      );
      final today = DateUtils.dateOnly(DateTime.now());
      final start = goal.startDate == null
          ? created
          : DateTime.parse(goal.startDate!);
      final end = goal.targetDate == null
          ? today
          : DateTime.parse(goal.targetDate!);
      final first = start.isAfter(created) ? start : created;
      final last = end.isBefore(today) ? end : today;
      if (last.isBefore(first)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('没有可补签的日期')));
        return;
      }
      final day = await showMemoDatePicker(
        context: context,
        firstDate: first,
        lastDate: last,
        initialDate: last,
        helpText: '补签 · ${habit.title}',
      );
      if (day == null || !context.mounted) return;
      final date = DateUtilsHelper.todayString(day);
      try {
        String message;
        if (await repo.isCompletedOn(habit.id, date)) {
          message = '当天已经打卡';
        } else if (!await repo.wasScheduled(habit, day)) {
          message = '当天未安排此习惯';
        } else {
          await repo.setCompletion(habit.id, date, true);
          if (!context.mounted) return;
          refreshAfterMutation(ref, goalId: goalId);
          message = '已补签 ${DateUtilsHelper.formatDisplay(date)}';
        }
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
        }
      } catch (error) {
        if (context.mounted) {
          showOperationError(context, action: '补签', error: error);
        }
      }
      return;
    }
    final deleting = action == _Action.deleteHabit;
    final changed = await _runMutation(
      context,
      action: deleting ? '删除习惯' : '更新习惯',
      mutation: () => deleting
          ? repo.deleteHabit(habit.id)
          : repo.updateHabit(habit.copyWith(paused: !habit.paused)),
    );
    if (!changed || !context.mounted) return;
    refreshAfterMutation(ref, goalId: goalId);
    if (deleting) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('「${habit.title}」已移至回收站')));
    }
  }

  Future<bool> _runMutation(
    BuildContext context, {
    required String action,
    required Future<void> Function() mutation,
  }) async {
    try {
      await mutation();
      return true;
    } catch (error) {
      if (context.mounted) {
        showOperationError(context, action: action, error: error);
      }
      return false;
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.onAdd});

  final String title;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          TextButton.icon(
            onPressed: onAdd,
            icon: const Icon(CupertinoIcons.plus, size: 16),
            label: Text('添加', semanticsLabel: '添加$title'),
          ),
        ],
      ),
    );
  }
}

class _SectionItems extends StatelessWidget {
  const _SectionItems({required this.empty, required this.children});

  final String empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 4),
        child: Text(empty, style: Theme.of(context).textTheme.bodySmall),
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index != 0) const Divider(indent: 50),
            child,
          ],
        ],
      ),
    );
  }
}

enum _Action {
  editHabit('编辑习惯', CupertinoIcons.pencil),
  pause('暂停习惯', CupertinoIcons.pause_circle),
  resume('恢复习惯', CupertinoIcons.play_circle),
  checkIn('补签', CupertinoIcons.calendar),
  deleteHabit('移至回收站', CupertinoIcons.trash),
  editPhase('编辑阶段', CupertinoIcons.pencil),
  deletePhase('删除阶段', CupertinoIcons.trash);

  const _Action(this.label, this.icon);

  final String label;
  final IconData icon;

  bool get destructive => this == deleteHabit || this == deletePhase;
}

class _ManageButton extends StatelessWidget {
  const _ManageButton({
    required this.name,
    required this.actions,
    required this.onSelected,
  });

  final String name;
  final List<_Action> actions;
  final ValueChanged<_Action> onSelected;

  Future<void> _showActions(BuildContext context) async {
    final selected = await showModalBottomSheet<_Action>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          top: false,
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(name, style: theme.textTheme.titleMedium),
              ),
              for (final action in actions)
                ListTile(
                  leading: Icon(action.icon, size: 21),
                  title: Text(action.label),
                  textColor: action.destructive
                      ? theme.colorScheme.error
                      : null,
                  iconColor: action.destructive
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                  onTap: () => Navigator.pop(context, action),
                ),
            ],
          ),
        );
      },
    );
    if (selected != null && context.mounted) onSelected(selected);
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: '管理$name',
      icon: const Icon(CupertinoIcons.ellipsis),
      onPressed: () => _showActions(context),
    );
  }
}

class _PhaseTile extends StatelessWidget {
  const _PhaseTile({
    required this.phase,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
  });

  final Phase phase;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dates = [
      if (phase.startDate != null)
        '${DateUtilsHelper.formatDisplay(phase.startDate, omitCurrentYear: true)}开始',
      if (phase.endDate != null)
        '${DateUtilsHelper.formatDisplay(phase.endDate, omitCurrentYear: true)}截止',
    ];
    return ListTile(
      leading: Semantics(
        checked: phase.completed,
        label: phase.name,
        child: Icon(
          phase.completed
              ? CupertinoIcons.checkmark_circle
              : CupertinoIcons.circle,
          size: 22,
          color: phase.completed ? colors.primary : colors.outline,
        ),
      ),
      onTap: onToggle,
      title: Text(phase.name),
      subtitle: dates.isEmpty ? null : Text(dates.join(' · ')),
      trailing: _ManageButton(
        name: phase.name,
        actions: const [_Action.editPhase, _Action.deletePhase],
        onSelected: (action) =>
            action == _Action.editPhase ? onEdit() : onDelete(),
      ),
    );
  }
}
