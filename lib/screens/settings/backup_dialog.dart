import 'package:flutter/material.dart';

import '../../services/backup_service.dart';
import '../../utils/date_utils.dart';

enum BackupAction { restore, clear }

class BackupDialog extends StatelessWidget {
  const BackupDialog({
    super.key,
    required this.preview,
    required this.current,
    this.fileName,
  });

  final BackupPreview preview;
  final Map<String, int> current;
  final String? fileName;

  static const _labels = {
    'goals': '目标',
    'tasks': '待办',
    'habitTasks': '习惯',
    'habitCompletions': '打卡记录',
    'focusHistory': '专注记录',
    'planTemplates': '时间模板',
    'planDays': '规划天数',
  };

  @override
  Widget build(BuildContext context) {
    final recovery = preview.isRecovery;
    final time = preview.exportedAt;
    final empty = _labels.keys.every((key) => (preview.count(key) ?? 0) == 0);
    final theme = Theme.of(context);
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final warning = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.error,
      fontWeight: FontWeight.w500,
    );
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(recovery ? '导入前副本' : '导入备份'),
      content: SizedBox(
        width: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (fileName != null)
              Text(fileName!, style: theme.textTheme.titleSmall),
            Text(
              time == null
                  ? '备份时间未知'
                  : DateUtilsHelper.formatDateTime(time.millisecondsSinceEpoch),
              style: caption,
            ),
            const SizedBox(height: 12),
            Text(empty ? '备份为空，继续将清空本机的目标和待办。' : '继续将覆盖本机记录。', style: warning),
            const SizedBox(height: 4),
            Text('覆盖前会自动保存本机数据，替换上一次的导入前副本。', style: caption),
            const Divider(height: 24),
            _row(
              '含回收站',
              '本机',
              recovery ? '副本' : '备份',
              theme.textTheme.titleSmall,
            ),
            for (final entry in _labels.entries)
              _row(
                entry.value,
                '${current[entry.key] ?? 0}',
                preview.count(entry.key)?.toString() ?? '保留',
                null,
              ),
            const Divider(height: 24),
            Text(
              preview.hasPreferences ? '恢复提醒时间、频率和今日排序。' : '旧备份不含提醒和排序，保留本机设置。',
              style: caption,
            ),
            if (preview.count('focusHistory') == null)
              Text('旧备份不含专注数据，保留本机计划和历史。', style: caption),
            Text('通知开关和系统权限不变。', style: caption),
          ],
        ),
      ),
      actions: [
        if (recovery)
          TextButton(
            onPressed: () => Navigator.pop(context, BackupAction.clear),
            child: Text(
              '删除副本',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, BackupAction.restore),
          child: Text(recovery ? '恢复此副本' : '覆盖并导入'),
        ),
      ],
    );
  }

  Widget _row(String name, String local, String incoming, TextStyle? style) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(flex: 3, child: Text(name, style: style)),
            Expanded(
              flex: 2,
              child: Text(local, textAlign: TextAlign.end, style: style),
            ),
            Expanded(
              flex: 2,
              child: Text(incoming, textAlign: TextAlign.end, style: style),
            ),
          ],
        ),
      );
}
