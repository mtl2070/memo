import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../../models/stats.dart';
import '../../widgets/achievement_panel.dart';
import '../../widgets/calendar_heatmap.dart';
import '../../widgets/difficulty_chart.dart';
import '../../widgets/stat_card.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';
import '../../widgets/task_insights.dart';

// 切月时保留上一月的完整视图和滚动位置，避免把旧数字标在新月份下。
final _selectedMonthStats = FutureProvider.autoDispose((ref) async {
  final month = ref.watch(statsMonthProvider);
  final stats = await ref.watch(appStatsProvider(month).future);
  return (month: month, stats: stats);
});

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  void _previousMonth(WidgetRef ref) {
    final current = ref.read(statsMonthProvider);
    if (current.month == 1) {
      ref.read(statsMonthProvider.notifier).state = StatsMonthKey(
        year: current.year - 1,
        month: 12,
      );
    } else {
      ref.read(statsMonthProvider.notifier).state = StatsMonthKey(
        year: current.year,
        month: current.month - 1,
      );
    }
  }

  void _nextMonth(WidgetRef ref) {
    final current = ref.read(statsMonthProvider);
    if (current.month == 12) {
      ref.read(statsMonthProvider.notifier).state = StatsMonthKey(
        year: current.year + 1,
        month: 1,
      );
    } else {
      ref.read(statsMonthProvider.notifier).state = StatsMonthKey(
        year: current.year,
        month: current.month + 1,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(_selectedMonthStats);
    final streakAsync = ref.watch(streakInfoProvider);
    final month = ref.watch(statsMonthProvider);
    final days = ref.watch(taskInsightsDaysProvider);

    return Scaffold(
      appBar: const MemoAppBar(title: Text('统计')),
      body: MemoRefreshIndicator(
        action: '刷新统计',
        onRefresh: () async {
          invalidateStatsViews(ref);
          await Future.wait<Object>([
            ref.read(appStatsProvider(month).future),
            ref.read(taskInsightsProvider(days).future),
            ref.read(streakInfoProvider.future),
          ]);
        },
        child: statsAsync.whenStable(
          keepDataOnError:
              !statsAsync.hasError || statsAsync.valueOrNull?.month == month,
          onRetry: () => ref.invalidate(appStatsProvider(month)),
          data: (result) {
            final monthKey = result.month;
            final stats = result.stats;
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                4,
                16,
                MediaQuery.paddingOf(context).bottom + 16,
              ),
              children: [
                if (stats.recentDays.isNotEmpty) _RecentActivity(stats: stats),
                const TaskInsights(),
                StatCardGrid(
                  children: [
                    StatCard(
                      label: '总目标',
                      value: '${stats.totalGoals}',
                      icon: CupertinoIcons.flag,
                      subtitle: '进行中 ${stats.inProgressGoals}',
                    ),
                    StatCard(
                      label: '已完成目标',
                      value: '${stats.completedGoals}',
                      icon: CupertinoIcons.rosette,
                      subtitle:
                          '完成率 ${stats.goalCompletionRate.toStringAsFixed(0)}%',
                    ),
                    StatCard(
                      label: '总待办',
                      value: '${stats.totalTasks}',
                      icon: CupertinoIcons.list_bullet,
                    ),
                    StatCard(
                      label: '已完成待办',
                      value: '${stats.completedTasks}',
                      icon: CupertinoIcons.checkmark_circle,
                      subtitle:
                          '完成率 ${stats.taskCompletionRate.toStringAsFixed(0)}%',
                    ),
                  ],
                ),
                CalendarHeatmap(
                  year: monthKey.year,
                  month: monthKey.month,
                  counts: stats.monthlyCompletions,
                  taskCount: stats.monthlyTaskCount,
                  habitCount: stats.monthlyHabitCount,
                  onPreviousMonth: () => _previousMonth(ref),
                  onNextMonth: () => _nextMonth(ref),
                ),
                DifficultyChart(distribution: stats.difficultyDistribution),
                streakAsync.whenStable(
                  keepDataOnError: true,
                  onRetry: () => ref.invalidate(streakInfoProvider),
                  loading: () => const SizedBox(
                    height: 80,
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (_, _) => TextButton(
                    onPressed: () => ref.invalidate(streakInfoProvider),
                    child: const Text('成就加载失败，点此重试'),
                  ),
                  data: (streakInfo) =>
                      AchievementPanel(streakInfo: streakInfo),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _RecentActivity extends StatelessWidget {
  const _RecentActivity({required this.stats});
  final AppStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final days = stats.recentDays;
    final delta = stats.recentTotal - stats.previousWeekTotal;
    final max = days.fold(
      1,
      (n, day) => n > day.tasks + day.habits ? n : day.tasks + day.habits,
    );
    final tasks = days.fold(0, (sum, day) => sum + day.tasks);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: '近 7 天完成 '),
                      TextSpan(
                        text: '${stats.recentTotal}',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const TextSpan(text: ' 项'),
                    ],
                  ),
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  delta == 0
                      ? '与前 7 天持平'
                      : '较前 7 天 ${delta > 0 ? "+" : ""}$delta',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final day in days)
                  Expanded(
                    child: Tooltip(
                      message:
                          '${day.date.month}月${day.date.day}日，待办 ${day.tasks} 项，习惯 ${day.habits} 次',
                      child: Column(
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${day.tasks + day.habits}',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: day == days.last
                                    ? colors.primary
                                    : colors.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 80,
                            width: 20,
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (day.habits + day.tasks == 0)
                                      Container(
                                        height: 3,
                                        color: colors.surfaceContainerHighest,
                                      ),
                                    Container(
                                      height: 80 * day.habits / max,
                                      color: colors.tertiary,
                                    ),
                                    Container(
                                      height: 80 * day.tasks / max,
                                      color: colors.primary,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              day == days.last
                                  ? '今天'
                                  : '${day.date.month}/${day.date.day}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: day == days.last
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 16,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _legend(context, colors.primary, '待办 $tasks 项'),
                _legend(
                  context,
                  colors.tertiary,
                  '习惯打卡 ${stats.recentTotal - tasks} 次',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _legend(BuildContext context, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(CupertinoIcons.circle_fill, color: color, size: 8),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}
