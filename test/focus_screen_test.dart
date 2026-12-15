import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/screens/focus/focus_screen.dart';
import 'package:memo_app/services/focus_session.dart';
import 'package:memo_app/services/notification_service.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/services/today_order_service.dart';
import 'package:memo_app/core/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/services/focus_store.dart';

class _FocusNotifications extends Fake implements NotificationService {
  @override
  Future<NotificationScheduleResult> rescheduleAll() async =>
      const NotificationScheduleResult.success();

  final scheduledBreaks = <bool>[];
  int cancellations = 0;
  int settingsOpened = 0;
  bool allowed = true;

  @override
  Future<void> scheduleFocusEnd(DateTime end, {required bool isBreak}) async {
    if (!allowed) {
      throw const FocusNotificationPermissionException('请在系统设置中允许 Memo 发送通知');
    }
    scheduledBreaks.add(isBreak);
  }

  @override
  Future<void> cancelFocusEnd() async => cancellations++;

  @override
  Future<void> openNotificationSettings() async => settingsOpened++;
}

void main() {
  late DatabaseHelper database;
  late FocusStore store;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    database = DatabaseHelper.forTesting(inMemoryDatabasePath);
    await database.database;
    store = FocusStore(database);
  });
  tearDown(() => database.close());

  testWidgets('关联同名习惯、暂停、继续、结束，不变更原事项', (tester) async {
    final alarm = _FocusNotifications();
    final items = [
      TodayItem(id: '1', title: '阅读', isHabit: false, completed: false),
      TodayItem(id: '2', title: '阅读', isHabit: false, completed: false),
      TodayItem(
        id: '1',
        title: '阅读',
        isHabit: true,
        completed: false,
        goalName: '学习',
      ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          notificationServiceProvider.overrideWithValue(alarm),
          todaySummaryProvider.overrideWith(
            (ref, day) async =>
                TodaySummary(items: items, completed: 0, total: items.length),
          ),
        ],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('关联事项');
    expect(find.text('待办 · 同名第 1 项'), findsOneWidget);
    expect(find.text('待办 · 同名第 2 项'), findsOneWidget);
    await tap('习惯 · 学习');
    await tester.tap(find.byTooltip('开始专注'));
    await tester.pumpAndSettle();
    final running = await store.load(DateTime.now());
    expect(running.subject?.isHabit, true);
    expect(running.subject?.id, '1');
    expect(alarm.scheduledBreaks, [false]);
    await tester.tap(find.byTooltip('暂停专注'));
    await tester.pumpAndSettle();
    expect(alarm.cancellations, 1);
    await tester.tap(find.byTooltip('继续专注'));
    await tester.pumpAndSettle();
    expect(alarm.scheduledBreaks, [false, false]);
    await tester.tap(find.byTooltip('提前结束专注'));
    await tester.pumpAndSettle();
    await tap('结束本轮');
    expect(find.byTooltip('开始专注'), findsOneWidget);
    expect(find.text('今日 0 轮'), findsOneWidget);
    expect(alarm.cancellations, 2);
    expect(items.every((item) => !item.completed), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('重开后手动开始休息，未能通知时照常计时', (tester) async {
    final earlier = DateTime.now().subtract(const Duration(minutes: 25));
    await store.save(
      await store.load(earlier),
      FocusSession.initial.start(earlier),
      earlier,
    );
    final alarm = _FocusNotifications()..allowed = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          notificationServiceProvider.overrideWithValue(alarm),
        ],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始休息'), findsOneWidget);
    expect(find.text('05:00'), findsOneWidget);
    await tester.tap(find.byTooltip('开始休息'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停休息'), findsOneWidget);
    expect(find.textContaining('允许 Memo 发送通知'), findsOneWidget);
    expect(find.textContaining('Exception:'), findsNothing);
    await tester.tap(find.text('打开系统通知设置'));
    await tester.pump();
    expect(alarm.settingsOpened, 1);
    await tester.tap(find.byTooltip('结束休息'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始专注'), findsOneWidget);
    expect(find.text('2 / 4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('整轮结束后由用户完成关联待办，清除排序并保留历史', (tester) async {
    final tasks = TaskRepository(database);
    final id = await tasks.createTask(title: '整理笔记');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(AppConstants.prefTodayOrder, ['t:$id', 'h:1']);
    final start = DateTime.now().subtract(const Duration(minutes: 25));
    final initial = await store.load(start);
    await store.save(
      initial,
      initial.select(FocusSubject(id, false, '整理笔记', null)).start(start),
      start,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          notificationServiceProvider.overrideWithValue(_FocusNotifications()),
        ],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect((await tasks.getTaskById(id))!.completed, isFalse);
    final button = find.text('完成关联待办');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect((await tasks.getTaskById(id))!.completed, isTrue);
    expect(await TodayOrderService().loadOrderKeys(), ['h:1']);
    expect(button, findsNothing);
    expect(find.text('已完成「整理笔记」'), findsOneWidget);
    expect((await store.days()).single['rounds'], 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('自定义专注时间和轮数，取消与无效输入保留原设置', (tester) async {
    final alarm = _FocusNotifications();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          notificationServiceProvider.overrideWithValue(alarm),
        ],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> openSettings() async {
      await tester.tap(find.byTooltip('专注设置'));
      await tester.pumpAndSettle();
    }

    final fields = find.byType(TextFormField);
    await openSettings();
    await tester.enterText(fields.first, '8');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('25:00'), findsOneWidget);

    await openSettings();
    await tester.enterText(fields.first, '12');
    await tester.enterText(fields.at(1), '6');
    await tester.enterText(fields.at(2), '19');
    await tester.enterText(fields.last, '0');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请输入'), findsOneWidget);
    await tester.enterText(fields.last, '3');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('12:00'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('关联事项'), findsOneWidget);
    expect((await store.load(DateTime.now())).plan, (
      minutes: 12,
      rounds: 3,
      shortBreak: 6,
      longBreak: 19,
    ));
    await tester.tap(find.byTooltip('开始专注'));
    await tester.pumpAndSettle();
    expect(alarm.scheduledBreaks, [false]);
    expect(find.byTooltip('专注设置'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
