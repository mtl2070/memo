import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../utils/date_utils.dart';
import 'tasks_screen.dart';

final _taskDetailsProvider = FutureProvider.autoDispose.family<Task?, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).getTaskById(id),
);

Future<void> showTaskTimes(
  BuildContext context, {
  required WidgetRef ref,
  required String taskId,
  required String title,
  required int? createdAt,
  required int? updatedAt,
  Task? task,
}) async {
  final selected = await showDialog<Task>(
    context: context,
    builder: (context) => Consumer(
      builder: (context, dialogRef, _) {
        final details = task == null
            ? dialogRef.watch(_taskDetailsProvider(taskId))
            : AsyncData<Task?>(task);
        final current = details.valueOrNull;
        return AlertDialog(
          scrollable: true,
          title: Text(current?.title ?? title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              details.when(
                loading: () => const LinearProgressIndicator(),
                error: (_, _) => TextButton.icon(
                  icon: const Icon(CupertinoIcons.arrow_clockwise),
                  label: const Text('详情加载失败，重试'),
                  onPressed: () =>
                      dialogRef.invalidate(_taskDetailsProvider(taskId)),
                ),
                data: (item) =>
                    item == null ? const Text('这条待办已移除') : _TaskDetails(item),
              ),
              const Divider(height: 24),
              _DetailRow('创建时间', Text(_time(current?.createdAt ?? createdAt))),
              _DetailRow(
                '更新时间',
                Text(_time(current == null ? updatedAt : current.updatedAt)),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
            if (current != null)
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, current),
                icon: const Icon(CupertinoIcons.pencil, size: 18),
                label: const Text('编辑'),
              ),
          ],
        );
      },
    ),
  );
  if (selected != null && context.mounted) {
    await showTaskForm(context, ref, task: selected);
  }
}

String _time(int? value) => value == null
    ? '暂无记录'
    : DateUtilsHelper.formatDateTime(value, includeSeconds: true);

class _TaskDetails extends StatelessWidget {
  const _TaskDetails(this.task);

  final Task task;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DetailRow('所属目标', TaskGoalName(goalId: task.goalId)),
        _DetailRow('优先级', Text(task.priority.label)),
        _DetailRow('开始日期', Text(DateUtilsHelper.formatDisplay(task.startDate))),
        _DetailRow('截止日期', Text(DateUtilsHelper.formatDisplay(task.dueDate))),
        _DetailRow('标签', Text(task.tags.isEmpty ? '无' : task.tags.join(' · '))),
        if (task.description.isNotEmpty)
          _DetailRow('备注', Text(task.description)),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        children: [
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          value,
        ],
      ),
    );
  }
}
