import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/enums.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/repositories/trash_repository.dart';
import 'package:memo_app/services/achievement_service.dart';
import 'package:memo_app/services/completed_service.dart';
import 'package:memo_app/services/progress_service.dart';
import 'package:memo_app/services/stats_service.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late DatabaseHelper db;
  late GoalRepository goals;
  late HabitRepository habits;
  late TaskRepository tasks;
  late ProgressService progress;
  late String goal;
  late HabitTask habit;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    db = DatabaseHelper.forTesting(inMemoryDatabasePath);
    goals = GoalRepository(db);
    habits = HabitRepository(db);
    tasks = TaskRepository(db);
    progress = ProgressService(goals, habits);
    goal = await goals.createGoal(
      name: '阅读',
      startDate: '2026-11-04',
      targetDate: '2026-11-08',
    );
    habit = HabitTask(
      id: 'daily',
      goalId: goal,
      title: '读书',
      createdAt: DateTime(2026, 11, 2).millisecondsSinceEpoch,
    );
    await habits.insertHabit(habit);
  });
  tearDown(() => db.close());

  test('提前建立不倒扣，到期后不增加应打卡日，阶段优先', () async {
    expect(await habits.getHabitsDueOn('2026-11-03'), isEmpty);
    expect((await habits.getDueWithGoals('2026-11-04')).single.goalName, '阅读');
    await habits.setCompletion(habit.id, '2026-11-04', true);
    expect(await habits.getDueWithGoals('2026-11-04'), isEmpty);
    expect(
      await progress.calculateGoalProgress(goal, asOf: DateTime(2026, 11, 4)),
      100,
    );
    expect(
      (await progress.getGoalsWithProgress(
        asOf: DateTime(2026, 11, 9),
      )).single.progress,
      20,
    );
    expect(await habits.getHabitsDueOn('2026-11-09'), isEmpty);
    await goals.createPhase(goalId: goal, name: '第一阶段');
    final phase = (await goals.getPhasesByGoalId(goal)).single;
    await goals.updatePhase(phase.copyWith(completed: true, name: '读完第一章'));
    await goals.createPhase(goalId: goal, name: '第二阶段');
    expect((await progress.getGoalsWithProgress()).single.progress, 50);
    expect(await progress.calculateGoalProgress(goal), 50);
  });

  test('暂停和改星期保留历史排期，恢复后暂停日不计入分母', () async {
    await habits.setCompletion(habit.id, '2026-11-04', true);
    await habits.updateHabit(
      habit.copyWith(paused: true),
      asOf: DateTime(2026, 11, 5),
    );
    expect(await habits.getHabitsDueOn('2026-11-05'), isEmpty);
    final sunday = habit.copyWith(
      type: HabitType.weekly,
      weekdays: [7],
      title: '读新书',
    );
    await habits.updateHabit(sunday, asOf: DateTime(2026, 11, 7));
    expect(await habits.getHabitsDueOn('2026-11-04'), hasLength(1));
    expect(await habits.getHabitsDueOn('2026-11-06'), isEmpty);
    expect(await habits.getHabitsDueOn('2026-11-07'), isEmpty);
    expect((await habits.getHabitsDueOn('2026-11-08')).single.title, '读新书');
    expect(
      (await progress.getGoalsWithProgress(
        asOf: DateTime(2026, 11, 8),
      )).single.progress,
      50,
    );
    await habits.setCompletion(habit.id, '2026-11-08', true);
    expect(
      await progress.calculateGoalProgress(goal, asOf: DateTime(2026, 11, 14)),
      100,
    );
    await habits.updateHabit(
      sunday.copyWith(paused: true),
      asOf: DateTime(2026, 11, 8),
    );
    await habits.updateHabit(sunday, asOf: DateTime(2026, 11, 8));
    expect(await (await db.database).query('habit_schedules'), hasLength(4));
  });

  test('回收站和恢复同步影响热力图、历史、连续天数和统计卡片', () async {
    final today = DateUtilsHelper.todayString();
    final now = DateTime.now();
    final task = await tasks.createTask(title: '任务');
    await tasks.setCompleted(task, true);
    await habits.setCompletion(habit.id, today, true);
    final stats = StatsService(goals, tasks, habits);
    final history = CompletedService(habits);
    final achievements = AchievementService(db);
    final trash = TrashRepository(db);
    Future<void> check(int count) async {
      final report = await stats.load(year: now.year, month: now.month);
      expect(report.monthlyCompletions[today] ?? 0, count);
      expect(report.recentTotal, count);
      expect(report.completedTasks, count == 2 ? 1 : 0);
      expect((await history.getGroupedByDate())[today]?.length ?? 0, count);
      expect(
        (await achievements.loadStreakInfo()).currentStreak,
        count > 0 ? 1 : 0,
      );
    }

    await check(2);
    await tasks.deleteTask(task);
    await check(1);
    await goals.deleteGoal(goal);
    await check(0);
    await trash.restore('goal', goal);
    await check(1);
    await trash.restore('task', task);
    await check(2);
  });

  test('跨年统计最近七日和前七日，月历独立切换', () async {
    for (final day in [
      '2025-12-21',
      '2025-12-25',
      '2025-12-26',
      '2025-12-31',
      '2026-01-01',
    ]) {
      await habits.setCompletion(habit.id, day, true);
    }
    final report = await StatsService(
      goals,
      tasks,
      habits,
    ).load(year: 2025, month: 12, asOf: DateTime(2026, 1, 1));
    expect(report.recentDays, hasLength(7));
    expect(report.recentTotal, 3);
    expect(report.previousWeekTotal, 2);
    expect(report.monthlyHabitCount, 4);
    expect(report.monthlyTaskCount, 0);
  });

  test('同日同名待办和习惯分页无重复、无遗漏', () async {
    final today = DateUtilsHelper.todayString();
    for (var i = 0; i < CompletedService.pageSize; i++) {
      final id = await tasks.createTask(title: '读书', goalId: goal);
      await tasks.setCompleted(id, true);
    }
    await habits.setCompletion(habit.id, today, true);
    final history = CompletedService(habits);
    final first = (await history.getGroupedByDate(
      limit: CompletedService.pageSize,
    ))[today]!;
    final rest = (await history.getGroupedByDate(
      offset: CompletedService.pageSize,
      limit: CompletedService.pageSize,
    ))[today]!;
    expect(
      first.map((item) => item.id).toSet(),
      hasLength(CompletedService.pageSize),
    );
    expect(
      first.every((item) => item.goalName == '阅读' && !item.isHabit),
      isTrue,
    );
    expect(rest.single.isHabit, isTrue);
  });
}
