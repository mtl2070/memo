import '../core/enums.dart';
import '../models/stats.dart';
import '../repositories/goal_repository.dart';
import '../repositories/habit_repository.dart';
import '../repositories/task_repository.dart';
import '../utils/date_utils.dart';

class StatsService {
  StatsService(this._goalRepo, this._taskRepo, this._habitRepo);

  final GoalRepository _goalRepo;
  final TaskRepository _taskRepo;
  final HabitRepository _habitRepo;

  Future<AppStats> load({
    required int year,
    required int month,
    DateTime? asOf,
  }) async {
    final goals = await _goalRepo.getAllGoals();
    final tasks = await _taskRepo.countTasks();
    final now = asOf ?? DateTime.now();
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    final first = DateTime(year, month);
    final last = DateTime(year, month + 1, 0);
    final monthly = await _habitRepo.activityCounts(first, last);
    final fortnight = !day(-13).isBefore(first) && !day(0).isAfter(last)
        ? monthly
        : await _habitRepo.activityCounts(day(-13), day(0));
    final recent = List.generate(14, (index) {
      final date = day(index - 13);
      final activity = fortnight[DateUtilsHelper.todayString(date)];
      return (
        date: date,
        tasks: activity?.tasks ?? 0,
        habits: activity?.habits ?? 0,
      );
    });

    final difficultyDistribution = {
      for (final d in GoalDifficulty.values) d: 0,
    };
    for (final goal in goals) {
      difficultyDistribution[goal.difficulty] =
          (difficultyDistribution[goal.difficulty] ?? 0) + 1;
    }

    return AppStats(
      totalGoals: goals.length,
      completedGoals: goals
          .where((g) => g.status == GoalStatus.completed)
          .length,
      inProgressGoals: goals
          .where((g) => g.status == GoalStatus.inProgress)
          .length,
      totalTasks: tasks.total,
      completedTasks: tasks.completed,
      difficultyDistribution: difficultyDistribution,
      monthlyCompletions: {
        for (final entry in monthly.entries)
          entry.key: entry.value.tasks + entry.value.habits,
      },
      monthlyTaskCount: monthly.values.fold(0, (sum, day) => sum + day.tasks),
      monthlyHabitCount: monthly.values.fold(0, (sum, day) => sum + day.habits),
      recentDays: recent.skip(7).toList(),
      previousWeekTotal: recent
          .take(7)
          .fold(0, (sum, day) => sum + day.tasks + day.habits),
    );
  }
}
