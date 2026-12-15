import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/day_plan.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/plan_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/services/backup_service.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late DatabaseHelper helper;
  late PlanRepository plans;
  late BackupService backups;
  const monday = '2026-12-14';
  const block = PlanBlock(540, 600, name: '自习', keys: ['t:1', 'h:1']);
  const schedule = PlanTemplate('上课日', [block], {1, 3});
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('memo_plan_');
    helper = DatabaseHelper.forTesting(path.join(temp.path, 'memo.db'));
    plans = PlanRepository(helper);
    backups = BackupService(helper);
  });
  tearDown(() async {
    await helper.close();
    await temp.delete(recursive: true);
  });

  test('v9 升级保留待办，可保存跨重启的独立日程', () async {
    final tasks = TaskRepository(helper);
    final task = await tasks.createTask(title: '原任务');
    final db = await helper.database;
    for (final table in ['plan_weekdays', 'plan_templates', 'plan_days']) {
      await db.execute('DROP TABLE $table');
    }
    await db.setVersion(9);
    await helper.close();
    await plans.saveDay(monday, [block]);
    await helper.close();
    expect((await tasks.getTaskById(task))?.title, '原任务');
    expect((await plans.loadDay(monday)).single.keys, ['t:1', 'h:1']);
    expect(await plans.loadDay('2026-12-15'), isEmpty);
  });

  test('仅初次按星期生成，模板不复制待办，手动改动、清空和其他日期相互独立', () async {
    expect(await plans.loadDay(monday), isEmpty);
    await plans.saveTemplate(schedule);
    final slot = (await plans.loadDay(monday)).single;
    expect(slot.keys, isEmpty);
    expect(slot.name, '自习');
    await plans.saveDay(monday, [block.at(600, 660)]);
    await plans.saveTemplate(
      const PlanTemplate('休息日', [PlanBlock(720, 780)], {1}),
    );
    expect((await plans.loadDay(monday)).single.start, 600);
    expect((await plans.loadDay('2026-12-21')).single.start, 720);
    expect((await plans.loadDay('2026-12-16')).single.start, 540);
    await plans.saveDay(monday, []);
    await helper.close();
    expect(await plans.loadDay(monday), isEmpty);
    await plans.saveTemplate(
      const PlanTemplate('阅读日', [PlanBlock(540, 630)], {3}),
      previousName: '上课日',
    );
    expect((await plans.loadDay('2026-12-16')).single.end, 600);
    expect((await plans.loadDay('2026-12-23')).single.end, 630);
    await plans.deleteTemplate('阅读日');
    expect(await plans.loadDay('2026-12-30'), isEmpty);
    expect((await plans.loadDay('2026-12-23')).single.end, 630);
  });

  test('查看历史仅加载原计划，不为未安排的日期套用星期模板或写入空计划', () async {
    await plans.saveTemplate(schedule);
    expect(await plans.loadSavedDay(monday), isEmpty);
    final db = await helper.database;
    expect(await db.query('plan_days'), isEmpty);
    await plans.saveDay(monday, [block]);
    expect((await plans.loadSavedDay(monday)).single.keys, block.keys);
    await plans.saveDay(monday, []);
    expect(await plans.loadSavedDay(monday), isEmpty);
    expect(await plans.loadDay(monday), isEmpty);
  });

  test('历史只显示已分配的事项，完成状态按所选日判断，回收站中的事项隐藏', () async {
    final tasks = TaskRepository(helper);
    final habits = HabitRepository(helper);
    final goals = GoalRepository(helper);
    final goal = await goals.createGoal(name: '学习');
    final t = await tasks.createTask(title: '作业', goalId: goal);
    final h = await habits.createHabit(title: '阅读', goalId: goal);
    final other = await tasks.createTask(title: '未分配');
    await tasks.setCompleted(other, true);
    await tasks.setCompleted(t, true);
    final completedDay = (await tasks.getTaskById(t))!.completedDate!;
    const past = '2001-01-01';
    await habits.setCompletion(h, past, true);
    final assigned = {'t:$t', 'h:$h', 't:missing'};
    final history = await plans.historicalItems(past, assigned);
    expect(history.map((item) => item.title), unorderedEquals(['作业', '阅读']));
    expect(history.singleWhere((item) => !item.isHabit).completed, isFalse);
    expect(history.singleWhere((item) => item.isHabit).completed, isTrue);
    expect(history.every((item) => item.goalName == '学习'), isTrue);
    final later = await plans.historicalItems(completedDay, assigned);
    expect(later.singleWhere((item) => !item.isHabit).completed, isTrue);
    expect(later.singleWhere((item) => item.isHabit).completed, isFalse);
    await goals.deleteGoal(goal, deleteRelated: false);
    final remaining = (await plans.historicalItems(past, assigned)).single;
    expect(remaining.id, t);
    expect(remaining.goalName, isNull);
    await tasks.deleteTask(t);
    expect(await plans.historicalItems(past, assigned), isEmpty);
  });

  test('待办在规划日前完成后保留在历史安排，习惯仍只参考规划日的打卡', () async {
    final tasks = TaskRepository(helper);
    final habits = HabitRepository(helper);
    final goal = await GoalRepository(helper).createGoal(name: '练习');
    final task = await tasks.createTask(title: '读书', goalId: goal);
    final other = await tasks.createTask(title: '未安排的待办');
    final habit = await habits.createHabit(title: '听课', goalId: goal);
    await tasks.setCompleted(other, true);
    await tasks.setCompleted(task, true);
    final completed = (await tasks.getTaskById(task))!.completedDate!;
    await habits.setCompletion(habit, completed, true);
    final day = DateTime.parse(completed);
    final next = DateUtilsHelper.todayString(
      DateTime(day.year, day.month, day.day + 1),
    );
    final assigned = {'t:$task', 'h:$habit'};
    expect(await plans.completedBefore(completed, assigned), isEmpty);
    final sameDay = await plans.historicalItems(completed, assigned);
    expect(
      sameDay.every((item) => item.completed && !item.completedEarly),
      isTrue,
    );
    final early = (await plans.completedBefore(next, assigned)).single;
    expect((early.id, early.title, early.goalName), (task, '读书', '练习'));
    expect(early.completed && early.completedEarly, isTrue);
    final saved = await plans.historicalItems(next, assigned);
    expect(saved.singleWhere((item) => !item.isHabit).completed, isTrue);
    expect(saved.singleWhere((item) => !item.isHabit).completedEarly, isTrue);
    expect(saved.singleWhere((item) => item.isHabit).completed, isFalse);
    expect(await plans.completedOn(next), isEmpty);
    await tasks.setCompleted(task, false);
    expect(await plans.completedBefore(next, assigned), isEmpty);
  });

  test('提前完成兼容旧时间戳，优先使用记录日期，不展示回收站和日期未知的待办', () async {
    final tasks = TaskRepository(helper);
    final db = await helper.database;
    final task = await tasks.createTask(title: '旧数据');
    final keys = {'t:$task'};
    Future<void> update(Map<String, Object?> values) async {
      await db.update('tasks', values, where: 'id = ?', whereArgs: [task]);
    }

    await update({'completed': 1});
    expect(await plans.completedBefore('2024-03-01', keys), isEmpty);
    await update({
      'completed_at': DateTime(2024, 2, 29, 0, 30).millisecondsSinceEpoch,
    });
    expect(await plans.completedBefore('2024-02-29', keys), isEmpty);
    expect((await plans.completedBefore('2024-03-01', keys)).single.id, task);
    await update({'completed_date': '2024-03-02'});
    expect(await plans.completedBefore('2024-03-01', keys), isEmpty);
    expect(await plans.completedBefore('2024-03-03', keys), hasLength(1));
    await tasks.deleteTask(task);
    expect(await plans.completedBefore('2024-03-03', keys), isEmpty);
  });

  test('时间段边界、重叠和空位按本地日期限制', () {
    expect(PlanBlock.freeAt([block], 525)!.end, 540);
    expect(PlanBlock.freeAt([block], 530), isNull);
    expect(PlanBlock.freeAt([block], 540), isNull);
    expect(PlanBlock.freeAt([block], 600)!.start, 600);
    expect(PlanBlock.freeAt([], 1425)!.range, '23:45–24:00');
    expect(PlanBlock.nextFree([const PlanBlock(0, 1440)], 600), isNull);
    expect(
      () => PlanBlock.encode([block, block.at(599, 630)]),
      throwsFormatException,
    );
    expect(() => PlanBlock.encode([block.at(-1, 60)]), throwsFormatException);
    expect(
      () => PlanBlock.encode([block.at(1425, 1441)]),
      throwsFormatException,
    );
  });

  test('重复安排共用原始待办和习惯状态，只取当天，删除与撤销同步', () async {
    final tasks = TaskRepository(helper);
    final habits = HabitRepository(helper);
    final day = DateUtilsHelper.todayString();
    final goal = await GoalRepository(helper).createGoal(name: '学习');
    final t = await tasks.createTask(title: '阅读');
    final h = await habits.createHabit(title: '阅读', goalId: goal);
    final session = block.withKeys(['t:$t', 'h:$h']);
    await plans.saveDay(day, [session, session.at(660, 720)]);
    await tasks.setCompleted(t, true);
    await habits.setCompletion(h, day, true);
    expect(await plans.completedOn(day), hasLength(2));
    expect(await tasks.countTodayTasksCompletedOn(day), 1);
    expect(await plans.completedOn('2001-01-01'), isEmpty);
    await tasks.setCompleted(t, false);
    expect((await plans.completedOn(day)).single.isHabit, isTrue);
    await habits.setCompletion(h, day, false);
    await tasks.setCompleted(t, true);
    await tasks.deleteTask(t);
    expect(await plans.completedOn(day), isEmpty);
  });

  test('备份带模板、星期、日程，旧备份保留本机规划，拒绝异常数据，导入前副本可恢复', () async {
    await plans.saveTemplate(schedule);
    await plans.saveDay(monday, [block]);
    final data =
        jsonDecode(utf8.decode(await backups.exportBytes()))
            as Map<String, dynamic>;
    await plans.saveDay(monday, []);
    await plans.deleteTemplate('上课日');
    await backups.importFromMap(data);
    expect((await plans.templates()).single.days, {1, 3});
    expect((await plans.loadDay(monday)).single.keys, block.keys);
    final recovery = (await backups.previewRecovery())!;
    await backups.restore(recovery);
    expect(await plans.templates(), isEmpty);
    expect(await plans.loadDay(monday), isEmpty);
    await plans.saveTemplate(schedule);
    final old = {...data}
      ..['version'] = '3.0'
      ..remove('planTemplates')
      ..remove('planDays')
      ..remove('planWeekdays');
    await backups.importFromMap(old);
    expect(await plans.templates(), hasLength(1));
    expect(await plans.loadDay(monday), isEmpty);
    for (final bad in [
      {...data}..remove('planDays'),
      {...old}..remove('preferences'),
      {
        ...data,
        'planTemplates': [
          {
            'name': '上课日',
            'blocks': PlanBlock.encode([block]),
          },
        ],
      },
      {
        ...data,
        'planWeekdays': [
          {'weekday': 9, 'template': '上课日'},
        ],
      },
      {
        ...data,
        'planWeekdays': [
          {'weekday': 3, 'template': '无'},
        ],
      },
      {
        ...data,
        'planDays': [
          {'day': monday, 'blocks': '[{}]'},
        ],
      },
    ]) {
      await expectLater(
        backups.importFromMap(bad),
        throwsA(isA<BackupValidationException>()),
      );
    }
    expect(await plans.loadDay(monday), isEmpty);
  });
}
