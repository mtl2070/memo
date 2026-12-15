import '../core/enums.dart';

class AppStats {
  AppStats({
    required this.totalGoals,
    required this.completedGoals,
    required this.inProgressGoals,
    required this.totalTasks,
    required this.completedTasks,
    required this.difficultyDistribution,
    required this.monthlyCompletions,
    this.recentDays = const [],
    this.previousWeekTotal = 0,
    this.monthlyTaskCount = 0,
    this.monthlyHabitCount = 0,
  });

  final int totalGoals;
  final int completedGoals;
  final int inProgressGoals;
  final int totalTasks;
  final int completedTasks;
  final Map<GoalDifficulty, int> difficultyDistribution;
  final Map<String, int> monthlyCompletions;
  final List<({DateTime date, int tasks, int habits})> recentDays;
  final int previousWeekTotal;
  final int monthlyTaskCount;
  final int monthlyHabitCount;

  int get recentTotal =>
      recentDays.fold(0, (sum, day) => sum + day.tasks + day.habits);

  double get taskCompletionRate =>
      totalTasks == 0 ? 0 : completedTasks / totalTasks * 100;

  double get goalCompletionRate =>
      totalGoals == 0 ? 0 : completedGoals / totalGoals * 100;
}
