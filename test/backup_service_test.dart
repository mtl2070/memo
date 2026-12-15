import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/constants.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/services/backup_service.dart';
import 'package:memo_app/services/focus_session.dart';
import 'package:memo_app/services/focus_store.dart';
import 'package:memo_app/services/notification_service.dart';
import 'package:memo_app/services/today_order_service.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temp;
  late DatabaseHelper helper;
  late BackupService backups;
  late TaskRepository tasks;
  late Database db;
  late SharedPreferences prefs;
  late File file;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    temp = await Directory.systemTemp.createTemp('memo_backup_test_');
    helper = DatabaseHelper.forTesting(path.join(temp.path, 'memo.db'));
    db = await helper.database;
    tasks = TaskRepository(helper);
    backups = BackupService(helper);
    file = File(path.join(temp.path, 'memo.json'));
  });

  tearDown(() async {
    await helper.close();
    await temp.delete(recursive: true);
  });

  test('预览并导入同一份已校验内容，副本跨重启可回退，允许删除且不覆盖当前库', () async {
    final first = await tasks.createTask(title: '文件中的待办');
    await file.writeAsBytes(await backups.exportBytes());
    final large = '🌟' * 170000;
    final second = await tasks.createTask(title: '本机新增', description: large);
    final preview = await backups.previewFile(file);
    expect(preview.count('tasks'), 1);
    expect(preview.exportedAt, isNotNull);
    expect((await backups.currentCounts())['tasks'], 2);
    expect(await backups.previewRecovery(), isNull);
    await file.writeAsString('已经换成错误的文件');
    await backups.restore(preview);
    expect((await tasks.getAllTasks()).single.id, first);
    expect(await db.query('backup_recovery'), hasLength(greaterThan(1)));
    expect(utf8.decode(await backups.exportBytes()), isNot(contains('本机新增')));
    await helper.close();
    final recovery = (await backups.previewRecovery())!;
    expect(recovery.isRecovery, isTrue);
    expect(recovery.count('tasks'), 2);
    await backups.restore(recovery);
    expect((await tasks.getTaskById(second))!.description, large);
    await expectLater(
      backups.clearRecovery(recovery),
      throwsA(isA<BackupValidationException>()),
    );
    final latest = (await backups.previewRecovery())!;
    expect(latest.count('tasks'), 1);
    await backups.clearRecovery(latest);
    expect(await backups.previewRecovery(), isNull);
    expect(await tasks.getAllTasks(), hasLength(2));
  });

  test('恢复排期、暂停、专注计划与记录、排序和提醒时间，保留设备开关及授权状态', () async {
    final goal = await GoalRepository(helper).createGoal(name: '日常');
    final habit = await HabitRepository(
      helper,
    ).createHabit(goalId: goal, title: '阅读');
    final task = await tasks.createTask(title: '写摘要');
    await db.update('habit_tasks', {'paused': 1});
    await db.insert('habit_schedules', {
      'habit_id': habit,
      'effective_date': '2026-12-01',
      'weekdays': '1,2,3,4,5,6,7',
      'paused': 1,
    });
    final order = ['h:$habit', 't:$task'];
    await prefs.setStringList(AppConstants.prefTodayOrder, order);
    await prefs.setInt(AppConstants.prefReminderHour, 17);
    await prefs.setInt(AppConstants.prefReminderMinute, 45);
    await prefs.setStringList(AppConstants.prefReminderSchedule, [
      'hourly',
      '600',
      '900',
    ]);
    await prefs.setBool(AppConstants.prefNotificationsEnabled, true);
    await prefs.setBool('notification_permission_requested', true);
    final start = DateTime(2026, 12, 3, 8);
    const plan = (minutes: 15, rounds: 2, shortBreak: 3, longBreak: 10);
    final store = FocusStore(helper);
    final initial = await store.load(start);
    await store.save(initial, initial.configure(plan).start(start), start);
    await store.load(start.add(const Duration(minutes: 15)));
    await file.writeAsBytes(await backups.exportBytes());
    final text = await file.readAsString();
    expect(text, isNot(contains('notification_permission_requested')));
    expect(text, isNot(contains(AppConstants.prefNotificationsEnabled)));
    await prefs.clear();
    await prefs.setInt(AppConstants.prefReminderHour, 6);
    await prefs.setBool(AppConstants.prefNotificationsEnabled, false);
    await db.delete('focus_history');
    await db.delete('focus_state');
    await db.delete('goals');
    await backups.importFromFile(file);
    expect((await db.query('habit_tasks')).single['paused'], 1);
    expect((await db.query('habit_schedules')).single['habit_id'], habit);
    expect((await store.load(start)).plan, plan);
    expect((await store.days()).single['rounds'], 1);
    expect(await TodayOrderService().loadOrderKeys(), order);
    final notifications = NotificationService(tasks);
    expect((await notifications.getReminderTime()).displayLabel, '17:45');
    expect(
      (await notifications.getReminderSchedule()).frequency,
      ReminderFrequency.hourly,
    );
    expect(await notifications.isEnabled(), isFalse);
    expect(await notifications.hasRequestedPermission(), isFalse);
    await backups.restore((await backups.previewRecovery())!);
    expect((await notifications.getReminderTime()).hour, 6);
    expect(
      (await notifications.getReminderSchedule()).frequency,
      ReminderFrequency.daily,
    );
    expect(await TodayOrderService().loadOrderKeys(), isEmpty);
    expect((await store.load(start)).plan, FocusSession.defaultPlan);
    expect(await store.days(), isEmpty);
  });

  test('旧备份从时间戳补齐完成日，保留已有日期、本地专注和设置', () async {
    final id = await tasks.createTask(title: '旧版已完成');
    final old = await backups.exportAll()
      ..remove('preferences')
      ..remove('focusState')
      ..remove('focusHistory')
      ..remove('habitSchedules')
      ..remove('unlockedAchievements');
    final row = Map<String, Object?>.from((old['tasks'] as List).single)
      ..remove('completed_date')
      ..['completed'] = 1
      ..['completed_at'] = DateTime(2026, 12, 5, 0, 2).millisecondsSinceEpoch;
    old['tasks'] = [row];
    await prefs.setInt(AppConstants.prefReminderHour, 21);
    final store = FocusStore(helper);
    final now = DateTime.now();
    final initial = await store.load(now);
    await store.save(initial, initial.start(now), now);
    for (final version in ['1.0', '2.0', '2.1', '2.2']) {
      old['version'] = version;
      await backups.importFromMap(old);
      expect((await tasks.getTaskById(id))!.completedDate, '2026-12-05');
      expect(prefs.getInt(AppConstants.prefReminderHour), 21);
      expect((await store.load(now)).deadline, isNotNull);
    }
    row['completed_date'] = '2026-12-04';
    await backups.importFromMap(old);
    expect((await tasks.getTaskById(id))!.completedDate, '2026-12-04');
    expect(await HabitRepository(helper).getCompletionCountsByMonth(2026, 12), {
      '2026-12-04': 1,
    });
  });

  test('无效设置、记录与排期在预览时拒绝，当前数据和上一份副本不改变', () async {
    final valid = await backups.exportAll();
    await tasks.createTask(title: '副本里的任务');
    await backups.importFromMap(valid);
    final current = await tasks.createTask(title: '当前待办');
    final previous = await db.query('backup_recovery');
    final settings = valid['preferences'] as Map;
    for (final bad in [
      {...valid}..remove('preferences'),
      {...valid}..remove('focusHistory'),
      {...valid, 'focusState': []},
      {
        ...valid,
        'preferences': {...settings, AppConstants.prefReminderHour: 24},
      },
      {
        ...valid,
        'preferences': {
          ...settings,
          AppConstants.prefNotificationsEnabled: true,
        },
      },
      {
        ...valid,
        'preferences': {
          ...settings,
          AppConstants.prefReminderSchedule: ['daily', '600', '300'],
        },
      },
      {
        ...valid,
        'preferences': {
          ...settings,
          AppConstants.prefTodayOrder: ['t:x', 't:x'],
        },
      },
      {
        ...valid,
        'focusState': [
          {'id': 1, 'payload': '{}'},
        ],
      },
      {
        ...valid,
        'habitSchedules': [
          {
            'habit_id': 'missing',
            'effective_date': DateUtilsHelper.todayString(),
            'paused': 0,
            'weekdays': '1',
          },
        ],
      },
    ]) {
      await file.writeAsString(jsonEncode(bad));
      await expectLater(
        backups.previewFile(file),
        throwsA(isA<BackupValidationException>()),
      );
    }
    expect((await tasks.getAllTasks()).single.id, current);
    expect(await db.query('backup_recovery'), previous);
  });

  test('导出保留回收站关联的标签，不带无引用的旧标签，也不清理原库', () async {
    final id = await tasks.createTask(title: '带标签', tags: ['可恢复']);
    await tasks.deleteTask(id);
    await db.insert('tags', {'id': 'unused', 'name': '旧标签'});
    final bytes = utf8.decode(await backups.exportBytes());
    expect(bytes, contains('可恢复'));
    expect(bytes, isNot(contains('旧标签')));
    expect(await db.query('tags'), hasLength(2));
  });

  test('写入中断时回滚全部业务表及上一份副本', () async {
    await tasks.createTask(title: '待导入');
    final backup = await backups.exportAll();
    await backups.importFromMap(backup);
    final previous = await db.query('backup_recovery');
    final current = await tasks.createTask(title: '需保留');
    await db.execute(
      "CREATE TRIGGER fail_insert BEFORE INSERT ON tasks BEGIN SELECT RAISE(ABORT, 'simulated error'); END",
    );
    await expectLater(
      backups.importFromMap(backup),
      throwsA(isA<DatabaseException>()),
    );
    expect(await tasks.getTaskById(current), isNotNull);
    expect(await db.query('backup_recovery'), previous);
  });
}
