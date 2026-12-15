import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database_helper.dart';
import '../models/achievement.dart';
import '../models/models.dart';
import '../models/stats.dart';
import '../repositories/goal_repository.dart';
import '../repositories/habit_repository.dart';
import '../repositories/task_repository.dart';
import '../repositories/trash_repository.dart';
import '../services/achievement_service.dart';
import '../services/backup_service.dart';
import '../services/focus_store.dart';
import '../services/notification_service.dart';
import '../services/progress_service.dart';
import '../services/stats_service.dart';
import '../services/completed_service.dart';
import '../services/today_order_service.dart';
import '../services/today_service.dart';
import '../widgets/memo_refresh_indicator.dart';

final databaseProvider = Provider<DatabaseHelper>((ref) {
  return DatabaseHelper.instance;
});

final goalRepositoryProvider = Provider<GoalRepository>((ref) {
  return GoalRepository(ref.watch(databaseProvider));
});

final taskRepositoryProvider = Provider<TaskRepository>((ref) {
  return TaskRepository(ref.watch(databaseProvider));
});

final habitRepositoryProvider = Provider<HabitRepository>((ref) {
  return HabitRepository(ref.watch(databaseProvider));
});

final progressServiceProvider = Provider<ProgressService>((ref) {
  return ProgressService(
    ref.watch(goalRepositoryProvider),
    ref.watch(habitRepositoryProvider),
  );
});

final todayOrderServiceProvider = Provider<TodayOrderService>((ref) {
  return TodayOrderService();
});

final todayServiceProvider = Provider<TodayService>((ref) {
  return TodayService(
    ref.watch(taskRepositoryProvider),
    ref.watch(habitRepositoryProvider),
    ref.watch(goalRepositoryProvider),
    ref.watch(todayOrderServiceProvider),
  );
});

final completedServiceProvider = Provider<CompletedService>((ref) {
  return CompletedService(ref.watch(habitRepositoryProvider));
});

final focusStoreProvider = Provider(
  (ref) => FocusStore(ref.watch(databaseProvider)),
);
final taskInsightsProvider = FutureProvider.autoDispose
    .family<TaskInsightsData, int>(
      (ref, days) => ref.watch(taskRepositoryProvider).insights(days),
    );
final restoredDataProvider = StateProvider<int>((ref) => 0);
final goalTasksProvider = FutureProvider.autoDispose.family<List<Task>, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).getTasksByGoalId(id),
);

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(ref.watch(databaseProvider));
});

final statsServiceProvider = Provider<StatsService>((ref) {
  return StatsService(
    ref.watch(goalRepositoryProvider),
    ref.watch(taskRepositoryProvider),
    ref.watch(habitRepositoryProvider),
  );
});

final trashRepositoryProvider = Provider<TrashRepository>((ref) {
  return TrashRepository(ref.watch(databaseProvider));
});

final achievementServiceProvider = Provider<AchievementService>((ref) {
  return AchievementService(ref.watch(databaseProvider));
});

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService(ref.watch(taskRepositoryProvider));
});

final statsMonthProvider = StateProvider<StatsMonthKey>((ref) {
  final now = DateTime.now();
  return StatsMonthKey(year: now.year, month: now.month);
});

class TodaySummary {
  const TodaySummary({
    required this.items,
    required this.completed,
    required this.total,
  });

  final List<TodayItem> items;
  final int completed;
  final int total;
}

class GoalDetailViewData {
  const GoalDetailViewData({
    required this.goal,
    required this.phases,
    required this.habits,
    required this.progress,
  });

  final Goal? goal;
  final List<Phase> phases;
  final List<HabitTask> habits;
  final double progress;
}

class StatsMonthKey {
  const StatsMonthKey({required this.year, required this.month});

  final int year;
  final int month;

  @override
  bool operator ==(Object other) {
    return other is StatsMonthKey && other.year == year && other.month == month;
  }

  @override
  int get hashCode => Object.hash(year, month);
}

final futureTasksProvider = FutureProvider.autoDispose
    .family<List<Task>, String>(
      (ref, today) => ref.watch(taskRepositoryProvider).getFutureTasks(today),
    );

final goalsWithProgressProvider = FutureProvider<List<GoalWithProgress>>((
  ref,
) async {
  return ref.read(progressServiceProvider).getGoalsWithProgress();
});

final trashItemsProvider = FutureProvider<List<TrashItem>>((ref) async {
  return ref.read(trashRepositoryProvider).getAllTrashItems();
});

final todaySummaryProvider = FutureProvider.family<TodaySummary, String>((
  ref,
  today,
) async {
  final service = ref.read(todayServiceProvider);
  final items = await service.getTodayItems(today);
  final completed = await service.getTodayCompletedCount(today);
  final total = items.length + completed;
  return TodaySummary(items: items, completed: completed, total: total);
});

final completedHistoryProvider =
    FutureProvider<Map<String, List<CompletedHistoryItem>>>((ref) async {
      return ref
          .read(completedServiceProvider)
          .getGroupedByDate(limit: CompletedService.pageSize);
    });

final appStatsProvider = FutureProvider.family<AppStats, StatsMonthKey>((
  ref,
  key,
) async {
  return ref.read(statsServiceProvider).load(year: key.year, month: key.month);
});

final streakInfoProvider = FutureProvider<StreakInfo>((ref) async {
  return ref.read(achievementServiceProvider).loadStreakInfo();
});

final goalDetailProvider = FutureProvider.family<GoalDetailViewData, String>((
  ref,
  goalId,
) async {
  final goal = await ref.read(goalRepositoryProvider).getGoalById(goalId);
  if (goal == null) {
    return const GoalDetailViewData(
      goal: null,
      phases: [],
      habits: [],
      progress: 0,
    );
  }
  final phases = await ref
      .read(goalRepositoryProvider)
      .getPhasesByGoalId(goalId);
  final habits = await ref
      .read(habitRepositoryProvider)
      .getHabitsByGoalId(goalId);
  final progress = await ref
      .read(progressServiceProvider)
      .calculateGoalProgress(
        goalId,
        goal: goal,
        phases: phases,
        habits: habits,
      );
  return GoalDetailViewData(
    goal: goal,
    phases: phases,
    habits: habits,
    progress: progress,
  );
});

/// 刷新时保留上一帧数据，避免整页 loading 导致组件树震荡。
extension MemoAsyncValueX<T> on AsyncValue<T> {
  Widget whenStable({
    required Widget Function(T data) data,
    Widget Function()? loading,
    Widget Function(Object error, StackTrace stackTrace)? error,
    VoidCallback? onRetry,
    bool keepDataOnError = false,
  }) {
    Widget buildError(Object err, StackTrace stack) =>
        error?.call(err, stack) ??
        _AsyncErrorView(error: err, onRetry: onRetry);
    final content = when(
      skipLoadingOnReload: true,
      skipError: keepDataOnError,
      loading:
          loading ?? () => const Center(child: CircularProgressIndicator()),
      error: buildError,
      data: data,
    );
    if (!keepDataOnError) return content;
    // 写入、恢复备份等触发的自动重读失败时，仍要显示原有的重试入口。
    return Builder(
      builder: (context) {
        if (hasValue &&
            hasError &&
            !MemoRefreshIndicator.handlesError(context, this.error!)) {
          return buildError(this.error!, stackTrace!);
        }
        return content;
      },
    );
  }
}

class _AsyncErrorView extends StatelessWidget {
  const _AsyncErrorView({required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 44,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text('内容加载失败', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                kDebugMode ? '$error' : '请稍后重试，你的数据不会因此丢失。',
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

void invalidateTaskViews(WidgetRef ref) {
  ref.invalidate(goalTasksProvider);
  ref.invalidate(futureTasksProvider);
  ref.invalidate(todaySummaryProvider);
  ref.invalidate(completedHistoryProvider);
}

void invalidateGoalViews(WidgetRef ref, {String? goalId}) {
  ref.invalidate(goalsWithProgressProvider);
  ref.invalidate(todaySummaryProvider);
  if (goalId != null) {
    ref.invalidate(goalDetailProvider(goalId));
  }
}

void invalidateStatsViews(WidgetRef ref) {
  ref.invalidate(taskInsightsProvider);
  ref.invalidate(appStatsProvider);
  ref.invalidate(streakInfoProvider);
}

void refreshCalendarDay(WidgetRef ref, DateTime previous, DateTime current) {
  // Keep a manually selected historical month when the calendar rolls over.
  final month = ref.read(statsMonthProvider);
  if (month.year == previous.year &&
      month.month == previous.month &&
      (month.year != current.year || month.month != current.month)) {
    ref.read(statsMonthProvider.notifier).state = StatsMonthKey(
      year: current.year,
      month: current.month,
    );
  }
  ref.invalidate(goalDetailProvider);
  ref.invalidate(goalsWithProgressProvider);
  invalidateStatsViews(ref);
  ref.read(dayRevisionProvider.notifier).state++;
}

final dayRevisionProvider = StateProvider<int>((ref) => 0);

void invalidateTrashViews(WidgetRef ref) {
  ref.invalidate(trashItemsProvider);
}

void invalidateAllViews(WidgetRef ref) {
  ref.read(restoredDataProvider.notifier).state++;
  invalidateTaskViews(ref);
  invalidateGoalViews(ref);
  invalidateStatsViews(ref);
  invalidateTrashViews(ref);
  ref.invalidate(goalDetailProvider);
}

void refreshAfterTaskChange(WidgetRef ref) {
  refreshTaskContainer(ProviderScope.containerOf(ref.context, listen: false));
}

void refreshTaskContainer(
  ProviderContainer container, {
  bool habitChanged = false,
}) {
  container.invalidate(todaySummaryProvider);
  container.invalidate(goalTasksProvider);
  container.invalidate(futureTasksProvider);
  container.invalidate(completedHistoryProvider);
  container.invalidate(trashItemsProvider);
  container.invalidate(appStatsProvider);
  container.invalidate(taskInsightsProvider);
  container.invalidate(streakInfoProvider);
  if (habitChanged) {
    container.invalidate(goalsWithProgressProvider);
    container.invalidate(goalDetailProvider);
  }
}

void refreshAfterTaskChangeDeferred(
  WidgetRef ref, {
  bool habitChanged = false,
}) {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  Future.microtask(
    () => refreshTaskContainer(container, habitChanged: habitChanged),
  );
}

void scheduleNotificationsRefresh(WidgetRef ref) {
  // 通知调度涉及数据库读取，放到后台避免阻塞 UI 动画。
  final service = ref.read(notificationServiceProvider);
  Future.microtask(service.rescheduleAll);
}

void refreshAfterMutation(WidgetRef ref, {String? goalId}) {
  refreshAfterTaskChange(ref);
  invalidateGoalViews(ref, goalId: goalId);
}

void refreshAfterMutationDeferred(WidgetRef ref, {String? goalId}) {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  Future.microtask(() {
    refreshTaskContainer(container);
    container.invalidate(goalsWithProgressProvider);
    if (goalId != null) container.invalidate(goalDetailProvider(goalId));
  });
}

/// @deprecated 使用 [refreshAfterMutation] 或更精确的 invalidate 方法。
void refreshData(WidgetRef ref) => refreshAfterMutation(ref);

/// @deprecated 使用 [refreshAfterMutationDeferred]。
void refreshDataDeferred(WidgetRef ref) => refreshAfterMutationDeferred(ref);
