import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/providers.dart';
import '../utils/date_utils.dart';

// 页面刷新与复盘卡片共用同一个时段，切换月份不重置选择。
final taskInsightsDaysProvider = StateProvider.autoDispose<int>((ref) => 7);

class TaskInsights extends ConsumerStatefulWidget {
  const TaskInsights({super.key});
  @override
  ConsumerState<TaskInsights> createState() => _TaskInsightsState();
}

class _TaskInsightsState extends ConsumerState<TaskInsights>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  String _duration(double? minutes) => switch (minutes) {
    null => '—',
    < 1 => '不足 1 分钟',
    < 60 => '${minutes.round()} 分钟',
    < 1440 => '${(minutes / 60).toStringAsFixed(1)} 小时',
    _ => '${(minutes / 1440).toStringAsFixed(1)} 天',
  };

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final selectedDays = ref.watch(taskInsightsDaysProvider);
    final data = ref.watch(taskInsightsProvider(selectedDays));
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text('待办复盘', style: theme.textTheme.titleMedium),
                CupertinoSlidingSegmentedControl<int>(
                  groupValue: selectedDays,
                  backgroundColor: colors.surfaceContainer,
                  thumbColor: theme.brightness == Brightness.dark
                      ? colors.surfaceContainerHighest
                      : colors.surface,
                  children: {
                    for (final days in [7, 30])
                      days: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: Text(
                          '近 $days 天',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: selectedDays == days
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            fontWeight: selectedDays == days
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                  },
                  onValueChanged: (value) {
                    if (value != null) {
                      ref.read(taskInsightsDaysProvider.notifier).state = value;
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            data.whenStable(
              keepDataOnError: true,
              onRetry: () => ref.invalidate(taskInsightsProvider(selectedDays)),
              data: (stats) {
                final delta = stats.created - stats.completed;
                final due = stats.withDeadline;
                final overdueRate = stats.open == 0
                    ? ''
                    : ' · ${(100 * stats.overdue / stats.open).round()}%';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        _metric(theme, '新增', '${stats.created}'),
                        _metric(theme, '完成', '${stats.completed}'),
                        _metric(
                          theme,
                          '净变化',
                          '${delta > 0 ? "+" : ""}$delta',
                          hint: '新增减去完成',
                          color: colors.primary,
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    _detail(
                      theme,
                      '按时完成',
                      due == 0
                          ? '—'
                          : '${stats.onTime}/$due · ${(100 * stats.onTime / due).round()}%',
                      hint: '仅统计有截止日期的已完成待办',
                    ),
                    _detail(
                      theme,
                      '平均耗时',
                      _duration(stats.averageMinutes),
                      hint: '从创建到完成',
                    ),
                    _detail(
                      theme,
                      '当前未完成',
                      '${stats.open} 项',
                      hint: '仅统计已开始的待办',
                    ),
                    _detail(
                      theme,
                      '已逾期',
                      '${stats.overdue} 项$overdueRate',
                      color: stats.overdue > 0 ? colors.error : null,
                    ),
                    if (stats.oldest case final oldest?)
                      _detail(
                        theme,
                        '最早积压',
                        '${oldest.title} · ${DateUtilsHelper.formatDisplay(oldest.day, omitCurrentYear: true)}起',
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _metric(
    ThemeData theme,
    String label,
    String value, {
    String? hint,
    Color? color,
  }) {
    final title = Text(label, style: theme.textTheme.bodySmall);
    return Expanded(
      child: Column(
        children: [
          hint == null ? title : Tooltip(message: hint, child: title),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: theme.textTheme.titleLarge?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _detail(
    ThemeData theme,
    String label,
    String value, {
    String? hint,
    Color? color,
  }) {
    final title = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: hint == null ? title : Tooltip(message: hint, child: title),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Text(
              value,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: theme.textTheme.titleSmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
