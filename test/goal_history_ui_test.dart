import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/enums.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/goals/goal_detail_screen.dart';
import 'package:memo_app/screens/goals/goals_screen.dart';
import 'package:memo_app/screens/stats/stats_screen.dart';
import 'package:memo_app/screens/today/completed_screen.dart';
import 'package:memo_app/services/completed_service.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late DatabaseHelper database;
  late GoalRepository goals;
  late HabitRepository habits;
  late String goal;
  late String habit;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    database = DatabaseHelper.forTesting(inMemoryDatabasePath);
    goals = GoalRepository(database);
    habits = HabitRepository(database);
    goal = await goals.createGoal(name: '读书');
    habit = await habits.createHabit(goalId: goal, title: '每天阅读');
  });
  tearDown(() => database.close());

  Future<void> show(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(database)],
        child: MaterialApp(theme: AppTheme.light(), home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('列表显示目标倒计时，起止日期和难度保留在详情', (tester) async {
    final now = DateTime.now();
    String day(int n) =>
        DateUtilsHelper.todayString(DateTime(now.year, now.month, now.day + n));
    final target = await goals.createGoal(
      name: '画画',
      startDate: day(-1),
      targetDate: day(15),
    );
    await goals.createGoal(name: '练琴', startDate: day(4));
    await goals.createGoal(name: '旅行', targetDate: day(-2));
    await show(tester, const GoalsScreen());
    expect(find.text('剩余 15 天'), findsOneWidget);
    expect(find.text('4 天后开始'), findsOneWidget);
    expect(find.text('已逾期 2 天'), findsOneWidget);
    expect(find.textContaining('中等'), findsNothing);
    await show(tester, GoalDetailScreen(goalId: target));
    expect(find.textContaining('中等'), findsOneWidget);
    expect(
      find.textContaining(
        DateUtilsHelper.formatDisplay(day(15), omitCurrentYear: true),
      ),
      findsOneWidget,
    );
  });

  testWidgets('编辑阶段、习惯并暂停恢复，原有记录和关联待办保留', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 920));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await goals.createPhase(goalId: goal, name: '第一章');
    await TaskRepository(database).createTask(title: '写读书笔记', goalId: goal);
    await habits.setCompletion(habit, '2026-01-01', true);
    await show(tester, GoalDetailScreen(goalId: goal));
    expect(find.text('写读书笔记'), findsOneWidget);
    await tester.tap(find.byTooltip('管理第一章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑阶段'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '序言');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('序言'), findsOneWidget);
    await tester.tap(find.text('每天阅读'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '晨读');
    await tester.tap(find.text('按星期'));
    await tester.pumpAndSettle();
    final tomorrow = DateTime.now().weekday % 7 + 1;
    await tester.tap(find.text('一二三四五六日'[tomorrow - 1]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('晨读'), findsOneWidget);
    expect((await habits.getHabitsByGoalId(goal)).single.weekdays, [
      for (var day = 1; day <= 7; day++)
        if (day != tomorrow) day,
    ]);
    for (final pause in [true, false]) {
      await tester.tap(find.byTooltip('管理晨读'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(pause ? '暂停习惯' : '恢复习惯'));
      await tester.pumpAndSettle();
      expect((await habits.getHabitsByGoalId(goal)).single.paused, pause);
      expect(
        await habits.getDueWithGoals(DateUtilsHelper.todayString()),
        hasLength(pause ? 0 : 1),
      );
    }
    expect(await habits.isCompletedOn(habit, '2026-01-01'), isTrue);
  });

  testWidgets('小屏新建按星期的习惯，默认选中今天且不能取消最后一天', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await show(tester, GoalDetailScreen(goalId: goal));
    final section = find.ancestor(
      of: find.text('习惯'),
      matching: find.byType(Row),
    );
    await tester.tap(find.descendant(of: section, matching: find.text('添加')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '整理摘录');
    await tester.tap(find.text('按星期'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final today = DateTime.now().weekday;
    await tester.tap(find.text('一二三四五六日'[today - 1]));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('添加')),
    );
    await tester.pumpAndSettle();
    final created = (await habits.getHabitsByGoalId(
      goal,
    )).singleWhere((h) => h.title == '整理摘录');
    expect(created.type, HabitType.weekly);
    expect(created.weekdays, [today]);
  });

  testWidgets('添加阶段后可取消永久删除，勾选与取消更新进度，全部完成后可结束目标', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await show(tester, GoalDetailScreen(goalId: goal));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('添加').first);
    await tester.enterText(find.byType(TextField), '序言');
    await tap(find.text('截止日期'));
    await tap(find.text('确定'));
    await tap(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('添加')),
    );
    final phase = (await goals.getPhasesByGoalId(goal)).single;
    expect(phase.endDate, DateUtilsHelper.todayString());
    await tap(find.byTooltip('管理序言'));
    await tap(find.text('删除阶段'));
    expect(find.textContaining('永久删除'), findsOneWidget);
    await tap(find.text('取消'));
    expect((await goals.getPhasesByGoalId(goal)).single.id, phase.id);
    await tap(find.text('序言'));
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining('阶段 1/1'), findsOneWidget);
    await tap(find.text('序言'));
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('标记目标已完成'), findsNothing);
    await tap(find.text('序言'));
    await tap(find.text('标记目标已完成'));
    expect((await goals.getGoalById(goal))!.status, GoalStatus.completed);
    expect(find.text('标记目标已完成'), findsNothing);
  });

  testWidgets('目标详情补签按原排期校验，重复提交不产生多条记录', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 920));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await show(tester, GoalDetailScreen(goalId: goal));
    Future<void> checkIn() async {
      await tester.tap(find.byTooltip('管理每天阅读'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('补签'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
    }

    await checkIn();
    expect(await habits.countCompletionsOn(DateUtilsHelper.todayString()), 1);
    await checkIn();
    expect(await habits.countCompletionsOn(DateUtilsHelper.todayString()), 1);
    expect(find.textContaining('近 7 天打卡率'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1,
    );
  });

  testWidgets('暂停日确认补签时提示未安排，不新增打卡记录', (tester) async {
    final original = (await habits.getHabitsByGoalId(goal)).single;
    await habits.updateHabit(original.copyWith(paused: true));
    await show(tester, GoalDetailScreen(goalId: goal));
    await tester.tap(find.byTooltip('管理每天阅读'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('补签'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('当天未安排此习惯'), findsOneWidget);
    expect(await habits.countCompletionsOn(DateUtilsHelper.todayString()), 0);
  });

  testWidgets('误撤后恢复原日期，批量加载更早记录', (tester) async {
    final now = DateTime.now();
    String day(int i) =>
        DateUtilsHelper.todayString(DateTime(now.year, now.month, now.day - i));
    for (var i = 1; i <= CompletedService.pageSize + 1; i++) {
      await habits.setCompletion(habit, day(i), true);
    }
    await show(tester, const CompletedScreen());
    final first = find.byKey(ValueKey('history-true-$habit-${day(1)}'));
    await tester.drag(first, const Offset(-240, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('撤销本次打卡'));
    await tester.pumpAndSettle();
    expect(await habits.isCompletedOn(habit, day(1)), isFalse);
    await tester.tap(find.text('恢复打卡'));
    await tester.pumpAndSettle();
    expect(await habits.isCompletedOn(habit, day(1)), isTrue);
    expect(await habits.isCompletedOn(habit, day(0)), isFalse);
    final more = find.text('加载更早记录');
    await tester.scrollUntilVisible(more, 460);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(more, findsNothing);
    expect(
      find.byKey(
        ValueKey('history-true-$habit-${day(CompletedService.pageSize + 1)}'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('小屏统计展示周趋势、复盘、月历和成就', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 660));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await habits.setCompletion(habit, DateUtilsHelper.todayString(), true);
    final repo = TaskRepository(database);
    final task = await repo.createTask(title: '活动');
    await repo.setCompleted(task, true);
    await show(tester, const StatsScreen());
    expect(find.text('近 7 天完成 2 项'), findsOneWidget);
    expect(find.text('待办复盘'), findsOneWidget);
    await tester.tap(find.text('近 30 天'));
    await tester.pumpAndSettle();
    final previous = find.byTooltip('上个月');
    await tester.scrollUntilVisible(
      previous,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('待办 1 项 · 习惯打卡 1 次 · 活跃 1 天'), findsOneWidget);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    expect(find.text('待办 0 项 · 习惯打卡 0 次 · 活跃 0 天'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('成就与连续打卡'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
