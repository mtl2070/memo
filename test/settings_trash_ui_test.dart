import 'package:flutter/cupertino.dart' show CupertinoPicker, CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/repositories/trash_repository.dart';
import 'package:memo_app/screens/settings/settings_screen.dart';
import 'package:memo_app/screens/trash/trash_screen.dart';
import 'package:memo_app/services/backup_service.dart';
import 'package:memo_app/services/notification_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Notifications extends NotificationService {
  _Notifications(super.tasks);

  bool enabled = false;
  int settingsRequests = 0;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<NotificationScheduleResult> setEnabled(bool value) async {
    enabled = value;
    return const NotificationScheduleResult.success();
  }

  @override
  Future<bool> canUseExactReminders() async => false;

  @override
  Future<String?> deliveryProblem() async => '系统通知已静音';

  @override
  Future<void> openNotificationSettings() async {
    settingsRequests++;
  }
}

void main() {
  late DatabaseHelper database;
  late TaskRepository tasks;
  late _Notifications notifications;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Memo',
      packageName: 'test',
      version: '1.0.5',
      buildNumber: '6',
      buildSignature: '',
    );
    database = DatabaseHelper.forTesting(inMemoryDatabasePath);
    await database.database;
    tasks = TaskRepository(database);
  });
  tearDown(() => database.close());

  Future<void> show(WidgetTester tester, Widget screen) async {
    // 在组件测试的时钟内创建提醒服务的异步队列。
    notifications = _Notifications(tasks);
    await tester.binding.setSurfaceSize(const Size(320, 660));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          notificationServiceProvider.overrideWithValue(notifications),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('提醒时间滚轮取消不写入，确定后生效，开关和权限入口可用', (tester) async {
    await show(tester, const SettingsScreen());
    final original = await notifications.getReminderTime();
    for (final action in ['取消', '确定']) {
      await tap(tester, '每日及截止提醒时间');
      await tester.drag(
        find.byType(CupertinoPicker).first,
        const Offset(0, -60),
      );
      await tester.pumpAndSettle();
      await tap(tester, action);
      final saved = await notifications.getReminderTime();
      expect(saved.hour == original.hour, action == '取消');
      expect(find.text(saved.displayLabel), findsOneWidget);
    }
    await tester.tap(find.byType(CupertinoSwitch));
    await tester.pumpAndSettle();
    expect(notifications.enabled, isTrue);
    expect(find.text('系统通知已静音'), findsOneWidget);
    expect(find.text('允许准点提醒'), findsOneWidget);
    await tap(tester, '打开系统通知设置');
    expect(notifications.settingsRequests, 1);
    await tap(tester, '待办提醒');
    expect(notifications.enabled, isFalse);
  });

  testWidgets('导入前副本须确认后才删除，取消保留副本，确认也不影响现有待办', (tester) async {
    final backups = BackupService(database);
    final current = await tasks.createTask(title: '保留');
    final saved = await backups.exportAll();
    await tasks.createTask(title: '副本内的待办');
    await backups.importFromMap(saved);

    await show(tester, const SettingsScreen());
    expect(find.text('明文 JSON'), findsOneWidget);
    for (final action in ['取消', '确认删除']) {
      await tester.ensureVisible(find.text('导入前副本'));
      await tap(tester, '导入前副本');
      expect(find.textContaining('覆盖本机记录'), findsOneWidget);
      expect(find.textContaining('替换上一次'), findsOneWidget);
      await tap(tester, '删除副本');
      expect(find.textContaining('无法用此副本恢复'), findsOneWidget);
      expect((await backups.previewRecovery())?.count('tasks'), 2);
      await tap(tester, action);
      expect(
        await backups.previewRecovery(),
        action == '取消' ? isNotNull : isNull,
      );
      expect((await tasks.getAllTasks()).single.id, current);
    }
  });

  testWidgets('回收站可恢复，永久删除目标前提示关联记录，取消后保留数据', (tester) async {
    final goals = GoalRepository(database);
    final id = await goals.createGoal(name: '读书');
    await HabitRepository(database).createHabit(goalId: id, title: '阅读');
    await goals.deleteGoal(id);
    await tasks.deleteTask(await tasks.createTask(title: '还书'));
    await show(tester, const TrashScreen());
    await tester.tap(find.byTooltip('管理还书'));
    await tester.pumpAndSettle();
    await tap(tester, '恢复');
    expect((await tasks.getAllTasks()).single.title, '还书');
    for (final action in ['取消', '删除']) {
      await tester.tap(find.byTooltip('管理读书'));
      await tester.pumpAndSettle();
      await tap(tester, '永久删除');
      expect(find.textContaining('阶段、习惯和打卡记录'), findsOneWidget);
      expect(find.textContaining('无法恢复'), findsOneWidget);
      await tap(tester, action);
      final remaining = await TrashRepository(database).getAllTrashItems();
      expect(remaining, hasLength(action == '取消' ? 1 : 0));
    }
    expect(find.text('回收站为空'), findsOneWidget);
    expect((await tasks.getAllTasks()).single.title, '还书');
  });
}
