import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui_feedback.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../utils/date_utils.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';
import '../../widgets/swipe_actions.dart';
import 'task_times_dialog.dart';
import 'tasks_screen.dart';

class FutureTasksScreen extends ConsumerWidget {
  const FutureTasksScreen({super.key, required this.today});
  final String today;

  Future<void> _complete(BuildContext context, WidgetRef ref, Task task) async {
    try {
      await ref.read(taskRepositoryProvider).setCompleted(task.id, true);
      if (!context.mounted) return;
      refreshAfterTaskChangeDeferred(ref);
      scheduleNotificationsRefresh(ref);
    } catch (error) {
      if (context.mounted) {
        showOperationError(context, action: '完成待办', error: error);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final upcoming = ref.watch(futureTasksProvider(today));
    return Scaffold(
      appBar: const MemoAppBar(title: Text('未来待办')),
      body: MemoRefreshIndicator(
        action: '刷新未来待办',
        onRefresh: () => ref.refresh(futureTasksProvider(today).future),
        child: upcoming.whenStable(
          keepDataOnError: true,
          onRetry: () => ref.invalidate(futureTasksProvider(today)),
          data: (tasks) {
            if (tasks.isEmpty) {
              return const MemoRefreshBody(
                child: EmptyState(
                  icon: CupertinoIcons.calendar,
                  title: '没有未来待办',
                ),
              );
            }
            final names = <String, int>{};
            final labels = <String>[];
            for (final task in tasks) {
              final start = DateUtilsHelper.formatDisplay(task.startDate!);
              final label = '待办「${task.title}」，$start 开始';
              labels.add(label);
              names.update(label, (count) => count + 1, ifAbsent: () => 1);
            }
            return ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              itemCount: tasks.length,
              itemBuilder: (context, index) {
                final task = tasks[index];
                final start = DateUtilsHelper.formatDisplay(
                  task.startDate,
                  omitCurrentYear: true,
                );
                final baseLabel = labels[index];
                final label = names[baseLabel]! > 1
                    ? '$baseLabel，列表第${index + 1}项'
                    : baseLabel;
                final details = [
                  if (task.dueDate == task.startDate)
                    start
                  else if (task.dueDate case final due?)
                    '$start – ${DateUtilsHelper.formatDisplay(due, omitCurrentYear: true)}'
                  else
                    '$start 开始',
                  ...task.tags,
                ];
                return Card(
                  key: ValueKey('future:${task.id}'),
                  child: SwipeActions(
                    label: label,
                    actions: taskRowActions(context, ref, task.id, label),
                    onTap: () => showTaskTimes(
                      context,
                      ref: ref,
                      taskId: task.id,
                      task: task,
                      title: task.title,
                      createdAt: task.createdAt,
                      updatedAt: task.updatedAt,
                    ),
                    child: ListTile(
                      title: Text(task.title),
                      subtitle: Text(details.join(' · ')),
                      trailing: Checkbox(
                        value: false,
                        semanticLabel: '完成$label',
                        onChanged: (_) => _complete(context, ref, task),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
