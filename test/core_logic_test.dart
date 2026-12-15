import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:memo_app/core/enums.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/repositories/trash_repository.dart';
import 'package:memo_app/services/backup_service.dart';
import 'package:memo_app/services/completed_service.dart';
import 'package:memo_app/services/progress_service.dart';
import 'package:memo_app/services/today_order_service.dart';
import 'package:memo_app/services/today_service.dart';
import 'package:memo_app/utils/date_utils.dart';

void main() {
  late Directory tempDirectory;
  late DatabaseHelper databaseHelper;
  late GoalRepository goalRepository;
  late TaskRepository taskRepository;
  late HabitRepository habitRepository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDirectory = await Directory.systemTemp.createTemp('memo_test_');
    databaseHelper = DatabaseHelper.forTesting(
      p.join(tempDirectory.path, 'test.db'),
    );
    await databaseHelper.database;
    goalRepository = GoalRepository(databaseHelper);
    taskRepository = TaskRepository(databaseHelper);
    habitRepository = HabitRepository(databaseHelper);
  });

  tearDown(() async {
    await databaseHelper.close();
    await tempDirectory.delete(recursive: true);
  });

  test('rejects incomplete backup without changing existing data', () async {
    await goalRepository.createGoal(name: '保留的目标');
    final service = BackupService(databaseHelper);

    await expectLater(
      service.importFromMap(<String, dynamic>{}),
      throwsA(isA<BackupValidationException>()),
    );

    expect(await goalRepository.getAllGoals(), hasLength(1));
  });

  test(
    'export and import preserve deleted parents and child records',
    () async {
      final goalId = await goalRepository.createGoal(name: '目标');
      final taskId = await taskRepository.createTask(
        title: '带标签待办',
        tags: const ['重要'],
      );
      final habitId = await habitRepository.createHabit(
        goalId: goalId,
        title: '习惯',
      );
      final today = DateUtilsHelper.todayString();
      await habitRepository.setCompletion(habitId, today, true);
      await taskRepository.deleteTask(taskId);
      await habitRepository.deleteHabit(habitId);
      await goalRepository.deleteGoal(goalId);

      final service = BackupService(databaseHelper);
      final backup = await service.exportAll();
      await service.importFromMap(backup);

      final db = await databaseHelper.database;
      expect(await db.query('goals'), hasLength(1));
      expect(await db.query('tasks'), hasLength(1));
      expect(await db.query('task_tag_links'), hasLength(1));
      expect(await db.query('habit_tasks'), hasLength(1));
      expect(await db.query('habit_completions'), hasLength(1));
    },
  );

  test('today query excludes completed tasks', () async {
    final taskId = await taskRepository.createTask(title: '今天完成');
    await taskRepository.setCompleted(taskId, true);

    final tasks = await taskRepository.getTasksForToday(
      DateUtilsHelper.todayString(),
    );

    expect(tasks, isEmpty);
  });

  test('only saved content changes replace the task update time', () async {
    final id = await taskRepository.createTask(
      title: '编辑记录',
      tags: ['工作', '本周'],
    );
    final original = (await taskRepository.getTaskById(id))!;
    expect(original.updatedAt, isNull);

    await taskRepository.setCompleted(id, true);
    await taskRepository.updateTask(
      original.copyWith(tags: [' 本周 ', '工作', '工作']),
    );
    final unchanged = (await taskRepository.getTaskById(id))!;
    expect(unchanged.updatedAt, isNull);
    expect(unchanged.completed, isTrue);

    final beforeSave = DateTime.now().millisecondsSinceEpoch;
    await taskRepository.updateTask(original.copyWith(tags: ['个人']));
    final edited = (await taskRepository.getTaskById(id))!;
    expect(
      edited.updatedAt,
      inInclusiveRange(beforeSave, DateTime.now().millisecondsSinceEpoch),
    );
    expect(edited.createdAt, original.createdAt);
    expect(edited.completed, isTrue);
    expect(edited.tags, ['个人']);
  });

  test('only a later edit replaces a recorded timestamp', () async {
    // Historical values make the check independent of clock resolution.
    final task = Task(
      id: 'previously-edited',
      title: '已编辑过的待办',
      createdAt: DateTime(2020, 1, 1).millisecondsSinceEpoch,
      updatedAt: DateTime(2020, 1, 2).millisecondsSinceEpoch,
    );
    await taskRepository.insertTask(task);
    final historical = (await taskRepository.getTaskById(task.id))!;
    await taskRepository.updateTask(historical);
    final unchanged = (await taskRepository.getTaskById(task.id))!;
    expect(unchanged.updatedAt, task.updatedAt);
    await taskRepository.updateTask(historical.copyWith(title: '再次编辑'));
    final latest = (await taskRepository.getTaskById(task.id))!;
    expect(latest.updatedAt, greaterThan(task.updatedAt!));
    expect(latest.createdAt, task.createdAt);
  });

  test('start date controls today independently of the deadline', () async {
    final anytime = await taskRepository.createTask(
      title: '随时可以准备',
      dueDate: '2026-11-10',
    );
    final scheduled = await taskRepository.createTask(
      title: '按期开始',
      startDate: '2026-11-08',
      dueDate: '2026-11-09',
    );
    Future<List<String>> todayIds(String date) async =>
        (await taskRepository.getTasksForToday(date)).map((t) => t.id).toList();

    expect(await todayIds('2026-11-07'), [anytime]);
    expect(await todayIds('2026-11-08'), unorderedEquals([anytime, scheduled]));
    expect(await todayIds('2026-11-10'), unorderedEquals([anytime, scheduled]));
    await taskRepository.setCompleted(scheduled, true);
    expect(await todayIds('2026-11-10'), [anytime]);
    await taskRepository.setCompleted(scheduled, false);
    final task = (await taskRepository.getTaskById(scheduled))!;
    await taskRepository.updateTask(task.copyWith(clearStartDate: true));
    expect(await todayIds('2026-11-07'), unorderedEquals([anytime, scheduled]));
    final updated = (await taskRepository.getTaskById(scheduled))!;
    expect(updated.dueDate, '2026-11-09');
  });

  test(
    'future tasks move into today on the start date and follow restoration',
    () async {
      const today = '2026-11-22';
      const tomorrow = '2026-11-23';
      final later = await taskRepository.createTask(
        title: '阅读',
        startDate: '2026-11-24',
      );
      final first = await taskRepository.createTask(
        title: '阅读',
        startDate: tomorrow,
        tags: ['课业'],
      );
      await taskRepository.createTask(title: '立即可做', dueDate: tomorrow);
      Future<List<String>> ids(String day) async =>
          (await taskRepository.getFutureTasks(
            day,
          )).map((task) => task.id).toList();
      expect(await ids(today), [first, later]);
      expect((await taskRepository.getFutureTasks(today)).first.tags, ['课业']);
      expect(await ids(tomorrow), [later]);
      expect(
        (await taskRepository.getTasksForToday(tomorrow)).map((t) => t.id),
        contains(first),
      );
      await taskRepository.setCompleted(first, true);
      expect(await ids(today), [later]);
      await taskRepository.setCompleted(first, false);
      await taskRepository.deleteTask(first);
      expect(await ids(today), [later]);
      await TrashRepository(databaseHelper).restore('task', first);
      expect(await ids(today), [first, later]);
    },
  );

  test(
    'history keeps undated legacy tasks and restores a single habit date',
    () async {
      final history = CompletedService(habitRepository);
      final goalId = await goalRepository.createGoal(name: '学习');
      final habitId = await habitRepository.createHabit(
        goalId: goalId,
        title: '阅读',
      );
      final oldId = await taskRepository.createTask(title: '阅读');
      final db = await databaseHelper.database;
      await db.update(
        'tasks',
        {'completed': 1},
        where: 'id = ?',
        whereArgs: [oldId],
      );
      await habitRepository.setCompletion(habitId, '2026-11-20', true);
      await habitRepository.setCompletion(habitId, '2026-11-21', true);
      final before = await history.getGroupedByDate();
      expect(before.keys, ['2026-11-21', '2026-11-20', '']);
      expect(before['']!.single.id, oldId);
      await habitRepository.setCompletion(habitId, '2026-11-20', false);
      final after = await history.getGroupedByDate();
      expect(after.keys, ['2026-11-21', '']);
      expect(after['2026-11-21']!.single.id, habitId);
      await taskRepository.setCompleted(oldId, false);
      expect((await history.getGroupedByDate()).containsKey(''), isFalse);
    },
  );

  test(
    'finishing a future task early keeps it outside the current workload',
    () async {
      final now = DateTime.now();
      final today = DateUtilsHelper.todayString(now);
      final tomorrow = DateUtilsHelper.todayString(
        DateTime(now.year, now.month, now.day + 1),
      );
      final early = await taskRepository.createTask(
        title: '提前做完',
        startDate: tomorrow,
      );
      final scheduled = await taskRepository.createTask(
        title: '今日要做',
        startDate: today,
      );
      await taskRepository.setCompleted(early, true);
      await taskRepository.setCompleted(scheduled, true);
      expect(await taskRepository.countTodayTasksCompletedOn(today), 1);
      expect(await taskRepository.getCompletedTasks(), hasLength(2));
    },
  );

  test(
    'backup preserves scheduled tasks and accepts earlier formats',
    () async {
      final id = await taskRepository.createTask(
        title: '整理资料',
        startDate: '2026-11-08',
        dueDate: '2026-11-13',
      );
      final original = (await taskRepository.getTaskById(id))!;
      await taskRepository.updateTask(original.copyWith(title: '整理新资料'));
      final edited = (await taskRepository.getTaskById(id))!;
      final service = BackupService(databaseHelper);
      final backup = await service.exportAll();
      final taskRow = Map<String, Object?>.from(
        (backup['tasks'] as List).single,
      );
      expect(taskRow['start_date'], '2026-11-08');
      expect(taskRow['updated_at'], isNotNull);
      await service.importFromMap(backup);
      final imported = (await taskRepository.getTaskById(id))!;
      expect(imported.startDate, '2026-11-08');
      expect(imported.updatedAt, edited.updatedAt);
      await expectLater(
        service.importFromMap({
          ...backup,
          'tasks': [
            {...taskRow, 'start_date': '2026-11-14'},
          ],
        }),
        throwsA(isA<BackupValidationException>()),
      );
      expect((await taskRepository.getTaskById(id))!.startDate, '2026-11-08');
      taskRow.remove('updated_at');
      await service.importFromMap({
        ...backup,
        'version': '2.1',
        'tasks': [taskRow],
      });
      final v21 = (await taskRepository.getTaskById(id))!;
      expect(v21.createdAt, original.createdAt);
      expect(v21.updatedAt, isNull);
      expect(v21.startDate, '2026-11-08');
      taskRow.remove('start_date');
      for (final version in ['1.0', '2.0']) {
        await service.importFromMap({
          ...backup,
          'version': version,
          'tasks': [taskRow],
        });
        final restored = (await taskRepository.getTaskById(id))!;
        expect(restored.startDate, isNull);
        expect(restored.dueDate, '2026-11-13');
      }
    },
  );

  test(
    'the same homework moves through start, due and overdue across days',
    () async {
      SharedPreferences.setMockInitialValues({});
      final service = TodayService(
        taskRepository,
        habitRepository,
        goalRepository,
        TodayOrderService(),
      );
      final taskId = await taskRepository.createTask(
        title: '周五交作业',
        startDate: '2026-11-11',
        dueDate: '2026-11-13',
      );
      expect(await service.getTodayItems('2026-11-10'), isEmpty);
      final start = (await service.getTodayItems('2026-11-11')).single;
      expect(start.startsToday, isTrue);
      expect(start.isDueToday || start.isOverdue, isFalse);
      final continued = (await service.getTodayItems('2026-11-12')).single;
      expect(continued.id, taskId);
      expect(continued.startsToday, isFalse);
      final due = (await service.getTodayItems('2026-11-13')).single;
      expect(due.isDueToday, isTrue);
      expect(due.isOverdue, isFalse);
      final late = (await service.getTodayItems('2026-11-14')).single;
      expect(late.isOverdue && late.justTurnedOverdue, isTrue);
      expect(late.isDueToday, isFalse);
      final later = (await service.getTodayItems('2026-11-15')).single;
      expect(later.isOverdue, isTrue);
      expect(later.justTurnedOverdue, isFalse);
      await taskRepository.setCompleted(taskId, true);
      expect(await service.getTodayItems('2026-11-15'), isEmpty);
    },
  );

  test('today query keeps incomplete due tasks', () async {
    await taskRepository.createTask(title: '未完成');
    final completedId = await taskRepository.createTask(title: '已完成');
    await taskRepository.setCompleted(completedId, true);

    final tasks = await taskRepository.getTasksForToday(
      DateUtilsHelper.todayString(),
    );

    expect(tasks, hasLength(1));
    expect(tasks.single.title, '未完成');
  });

  test(
    'setting habit completion is idempotent under duplicate requests',
    () async {
      final goalId = await goalRepository.createGoal(name: '目标');
      final habitId = await habitRepository.createHabit(
        goalId: goalId,
        title: '习惯',
      );
      final today = DateUtilsHelper.todayString();

      await Future.wait([
        habitRepository.setCompletion(habitId, today, true),
        habitRepository.setCompletion(habitId, today, true),
      ]);

      final db = await databaseHelper.database;
      final rows = await db.query('habit_completions');
      expect(rows, hasLength(1));
    },
  );

  test('habit progress counts every due habit instance', () async {
    final goalId = await goalRepository.createGoal(name: '目标');
    final firstHabit = await habitRepository.createHabit(
      goalId: goalId,
      title: '习惯一',
    );
    await habitRepository.createHabit(goalId: goalId, title: '习惯二');
    final today = DateUtilsHelper.todayString();
    await habitRepository.setCompletion(firstHabit, today, true);

    final progress = await ProgressService(
      goalRepository,
      habitRepository,
    ).calculateGoalProgress(goalId);

    expect(progress, 50);
  });

  test('purging during import preserves the reimported active goal', () async {
    final goalId = await goalRepository.createGoal(name: '恢复的目标');
    final habitId = await habitRepository.createHabit(
      goalId: goalId,
      title: '阅读',
    );
    await habitRepository.setCompletion(habitId, '2026-11-20', true);
    final service = BackupService(databaseHelper);
    final backup = await service.exportAll();
    final db = await databaseHelper.database;
    await db.update(
      'goals',
      {'deleted_at': 1},
      where: 'id = ?',
      whereArgs: [goalId],
    );

    // Whichever transaction gets the write lock first, the active backup survives.
    await Future.wait([
      TrashRepository(databaseHelper).purgeExpired(),
      service.importFromMap(backup),
    ]);

    expect((await goalRepository.getGoalById(goalId))?.name, '恢复的目标');
    expect(await habitRepository.isCompletedOn(habitId, '2026-11-20'), isTrue);
  });

  test(
    'purging counts expired trash entries and cleans up their children',
    () async {
      final goalId = await goalRepository.createGoal(name: '旧目标');
      await goalRepository.createPhase(goalId: goalId, name: '第一阶段');
      final child = await habitRepository.createHabit(
        goalId: goalId,
        title: '随目标删除',
      );
      final independent = await habitRepository.createHabit(
        goalId: goalId,
        title: '独立删除',
      );
      await habitRepository.deleteHabit(independent);
      await goalRepository.deleteGoal(goalId);
      final activeGoal = await goalRepository.createGoal(name: '保留目标');
      final expired = await habitRepository.createHabit(
        goalId: activeGoal,
        title: '已过期',
      );
      final fresh = await habitRepository.createHabit(
        goalId: activeGoal,
        title: '仍可恢复',
      );
      await habitRepository.deleteHabit(expired);
      await habitRepository.deleteHabit(fresh);
      for (final id in [child, independent, expired, fresh]) {
        await habitRepository.setCompletion(id, '2026-11-20', true);
      }
      final activeTask = await taskRepository.createTask(
        title: '保留待办',
        goalId: goalId,
      );
      final expiredTask = await taskRepository.createTask(
        title: '过期待办',
        tags: ['课业'],
      );
      final db = await databaseHelper.database;
      await db.update(
        'goals',
        {'deleted_at': 1},
        where: 'id = ?',
        whereArgs: [goalId],
      );
      await db.update(
        'habit_tasks',
        {'deleted_at': 1},
        where: 'id != ?',
        whereArgs: [fresh],
      );
      await db.update(
        'tasks',
        {'deleted_at': 1},
        where: 'id = ?',
        whereArgs: [expiredTask],
      );

      final trash = TrashRepository(databaseHelper);
      expect(await trash.purgeExpired(), 4);
      expect((await db.query('goals')).single['id'], activeGoal);
      expect(await db.query('phases'), isEmpty);
      expect((await db.query('habit_tasks')).single['id'], fresh);
      expect((await db.query('habit_completions')).single['habit_id'], fresh);
      final task = (await db.query('tasks')).single;
      expect(task['id'], activeTask);
      expect(task['goal_id'], isNull);
      expect(await db.query('task_tag_links'), isEmpty);
      expect(await trash.purgeExpired(), 0);
    },
  );

  test('restoring goal only restores habits deleted with that goal', () async {
    final goalId = await goalRepository.createGoal(name: '目标');
    final independentlyDeleted = await habitRepository.createHabit(
      goalId: goalId,
      title: '提前删除',
    );
    final cascadeDeleted = await habitRepository.createHabit(
      goalId: goalId,
      title: '随目标删除',
      type: HabitType.weekly,
      weekdays: [DateTime.now().weekday],
    );
    await habitRepository.deleteHabit(independentlyDeleted);
    await goalRepository.deleteGoal(goalId);

    await TrashRepository(databaseHelper).restore('goal', goalId);

    final db = await databaseHelper.database;
    final first = await db.query(
      'habit_tasks',
      where: 'id = ?',
      whereArgs: [independentlyDeleted],
    );
    final second = await db.query(
      'habit_tasks',
      where: 'id = ?',
      whereArgs: [cascadeDeleted],
    );
    expect(first.single['deleted_at'], isNotNull);
    expect(second.single['deleted_at'], isNull);
  });

  test(
    'version 2 database migrates fields, achievements and indexes',
    () async {
      final migrationPath = p.join(tempDirectory.path, 'migration.db');
      final oldDatabase = await databaseFactory.openDatabase(
        migrationPath,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE habit_tasks (
              id TEXT PRIMARY KEY,
              goal_id TEXT NOT NULL,
              title TEXT NOT NULL,
              type TEXT NOT NULL DEFAULT 'daily',
              frequency INTEGER NOT NULL DEFAULT 1,
              weekdays TEXT NOT NULL DEFAULT '1,2,3,4,5,6,7',
              created_at INTEGER NOT NULL,
              deleted_at INTEGER
            )
          ''');
            await db.execute('''
            CREATE TABLE tasks (
              id TEXT PRIMARY KEY,
              title TEXT NOT NULL,
              description TEXT NOT NULL DEFAULT '',
              due_date TEXT,
              priority TEXT NOT NULL DEFAULT 'medium',
              completed INTEGER NOT NULL DEFAULT 0,
              goal_id TEXT,
              created_at INTEGER NOT NULL,
              completed_at INTEGER,
              deleted_at INTEGER
            )
          ''');
            await db.insert('habit_tasks', {
              'id': 'habit-1',
              'goal_id': 'goal-1',
              'title': '旧习惯',
              'type': 'daily',
              'frequency': 1,
              'weekdays': '1,2,3,4,5,6,7',
              'created_at': 1,
            });
            await db.insert('tasks', {
              'id': 'old-task',
              'title': '旧待办',
              'created_at': 1,
              'due_date': '2026-11-13',
            });
          },
        ),
      );
      await oldDatabase.close();

      final migratedHelper = DatabaseHelper.forTesting(migrationPath);
      final migrated = await migratedHelper.database;
      final columns = await migrated.rawQuery('PRAGMA table_info(habit_tasks)');
      final taskColumns = await migrated.rawQuery('PRAGMA table_info(tasks)');
      final table = await migrated.query(
        'sqlite_master',
        where: 'type = ? AND name = ?',
        whereArgs: ['table', 'unlocked_achievements'],
      );
      final habit = await migrated.query('habit_tasks');
      final indexes = await migrated.query(
        'sqlite_master',
        columns: ['name'],
        where: 'type = ?',
        whereArgs: ['index'],
      );
      final indexNames = indexes.map((row) => row['name']);

      expect(
        columns.map((column) => column['name']),
        contains('deleted_by_goal'),
      );
      expect(
        taskColumns.map((column) => column['name']),
        containsAll(['completed_date', 'start_date', 'updated_at']),
      );
      final oldTask = (await migrated.query('tasks')).single;
      expect(oldTask['created_at'], 1);
      expect(oldTask['updated_at'], isNull);
      expect(oldTask['start_date'], isNull);
      expect(oldTask['due_date'], '2026-11-13');
      expect(table, hasLength(1));
      expect(habit.single['deleted_by_goal'], 0);
      expect(habit.single['paused'], 0);
      expect(await migrated.query('focus_history'), isEmpty);
      expect(await migrated.query('habit_schedules'), isEmpty);
      expect(indexNames, contains('idx_tasks_goal_id'));
      expect(indexNames, contains('idx_habits_goal_id'));
      await migratedHelper.close();
    },
  );
}
