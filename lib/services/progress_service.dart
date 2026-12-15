import '../models/models.dart';
import '../repositories/goal_repository.dart';
import '../repositories/habit_repository.dart';
import '../utils/date_utils.dart';

class ProgressService {
  ProgressService(this._goalRepo, this._habitRepo);

  final GoalRepository _goalRepo;
  final HabitRepository _habitRepo;

  Future<double> calculateGoalProgress(
    String goalId, {
    DateTime? asOf,
    Goal? goal,
    List<Phase>? phases,
    List<HabitTask>? habits,
  }) async {
    goal ??= await _goalRepo.getGoalById(goalId);
    if (goal == null) return 0;
    phases ??= await _goalRepo.getPhasesByGoalId(goalId);
    if (phases.isNotEmpty) {
      return phases.where((phase) => phase.completed).length /
          phases.length *
          100;
    }
    habits ??= await _habitRepo.getHabitsByGoalId(goalId);
    if (habits.isEmpty) return 0;
    final week = await _loadWeek(asOf ?? DateTime.now(), goalId: goalId);
    return week.rate(goal, habits);
  }

  Future<List<GoalWithProgress>> getGoalsWithProgress({DateTime? asOf}) async {
    final goals = await _goalRepo.getAllGoals();
    if (goals.isEmpty) return [];
    final phaseCounts = await _goalRepo.phaseCounts();
    final grouped = <String, List<HabitTask>>{};
    for (final habit in await _habitRepo.getAllHabits()) {
      grouped.putIfAbsent(habit.goalId, () => []).add(habit);
    }
    final week = grouped.keys.any((id) => !phaseCounts.containsKey(id))
        ? await _loadWeek(asOf ?? DateTime.now())
        : null;
    return goals.map((goal) {
      final counts = phaseCounts[goal.id];
      final habits = grouped[goal.id] ?? const <HabitTask>[];
      return GoalWithProgress(
        goal: goal,
        progress: counts == null
            ? week?.rate(goal, habits) ?? 0
            : counts.completed / counts.total * 100,
        phaseCount: counts?.total ?? 0,
        completedPhaseCount: counts?.completed ?? 0,
        habitCount: habits.length,
      );
    }).toList();
  }

  Future<_HabitWeek> _loadWeek(DateTime today, {String? goalId}) async {
    final days = List.generate(7, (index) {
      final date = DateTime(today.year, today.month, today.day - index);
      return (date: DateUtilsHelper.todayString(date), weekday: date.weekday);
    });
    final first = days.last.date;
    final last = days.first.date;
    return _HabitWeek(
      days,
      await _habitRepo.completionsBetween(first, last, goalId: goalId),
      await _habitRepo.schedulesBetween(first, last, goalId: goalId),
    );
  }
}

class _HabitWeek {
  const _HabitWeek(this.days, this.completed, this.schedules);

  final List<({String date, int weekday})> days;
  final Set<(String, String)> completed;
  final Map<String, List<HabitSchedule>> schedules;

  double rate(Goal goal, List<HabitTask> habits) {
    var due = 0;
    var done = 0;
    for (final habit in habits) {
      final created = DateUtilsHelper.todayString(
        DateTime.fromMillisecondsSinceEpoch(habit.createdAt),
      );
      final history = schedules[habit.id] ?? const <HabitSchedule>[];
      for (final day in days) {
        if (day.date.compareTo(created) < 0 ||
            (goal.startDate != null &&
                day.date.compareTo(goal.startDate!) < 0) ||
            (goal.targetDate != null &&
                day.date.compareTo(goal.targetDate!) > 0)) {
          continue;
        }
        if (!HabitSchedule.includes(habit, history, day.date, day.weekday)) {
          continue;
        }
        due++;
        if (completed.contains((habit.id, day.date))) done++;
      }
    }
    return due == 0 ? 0 : done / due * 100;
  }
}
