import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/focus/focus_screen.dart';
import 'package:memo_app/screens/today/today_screen.dart';
import 'package:memo_app/services/focus_session.dart';
import 'package:memo_app/services/focus_store.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:memo_app/widgets/task_insights.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseHelper db;
  late TaskRepository tasks;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = DatabaseHelper.forTesting(inMemoryDatabasePath);
    await db.database;
    tasks = TaskRepository(db);
  });
  tearDown(() => db.close());

  Widget app(Widget child) => ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db)],
    child: MaterialApp(home: child),
  );

  test('7/30 天分别计算新增、按时率和耗时，未开始和回收站不计入逾期', () async {
    final today = DateTime(2026, 12, 31, 12);
    for (final n in [1, 2, 3, 4, 5]) {
      final day = n == 1 ? 4 : 28;
      await tasks.insertTask(
        Task(
          id: '$n',
          title: 'task$n',
          createdAt: DateTime(2026, 12, day, 10).millisecondsSinceEpoch,
          completed: n < 3,
          completedAt: n < 3
              ? DateTime(2026, 12, day, 11).millisecondsSinceEpoch
              : null,
          completedDate: n < 3
              ? '2026-12-${day.toString().padLeft(2, "0")}'
              : null,
          startDate: n == 4 ? '2027-01-01' : null,
          dueDate: n == 4 ? '2027-01-02' : '2026-12-27',
        ),
      );
    }
    await tasks.deleteTask('5');
    final week = await tasks.insights(7, asOf: today);
    final month = await tasks.insights(30, asOf: today);
    expect(
      (week.created, week.completed, week.withDeadline, week.onTime),
      (3, 1, 1, 0),
    );
    expect(
      (month.created, month.completed, month.withDeadline, month.onTime),
      (4, 2, 2, 1),
    );
    expect(week.averageMinutes, 60);
    expect((week.open, week.overdue, week.oldest?.title), (1, 1, 'task3'));
  });

  testWidgets('跨年跟随本月，主动翻看的历史月份保持不动', (tester) async {
    late WidgetRef ref;
    await tester.pumpWidget(
      app(
        Consumer(
          builder: (_, r, child) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    const dec = StatsMonthKey(year: 2026, month: 12);
    ref.read(statsMonthProvider.notifier).state = dec;
    refreshCalendarDay(ref, DateTime(2026, 12, 31), DateTime(2027, 1));
    expect(
      ref.read(statsMonthProvider),
      const StatsMonthKey(year: 2027, month: 1),
    );
    ref.read(statsMonthProvider.notifier).state = dec;
    refreshCalendarDay(ref, DateTime(2027, 1, 31), DateTime(2027, 2));
    expect(ref.read(statsMonthProvider), dec);
    expect(ref.read(dayRevisionProvider), 2);
  });

  testWidgets('切换待办复盘时段', (tester) async {
    await tester.pumpWidget(app(const Scaffold(body: TaskInsights())));
    await tester.pumpAndSettle();
    expect(find.text('新增'), findsOneWidget);
    await tester.tap(find.text('近 30 天'));
    await tester.pumpAndSettle();
    expect(find.text('平均耗时'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('今日顶栏能从搜索检索跨日期待办', (tester) async {
    await tasks.createTask(title: '下月续签', startDate: '2099-01-12');
    await tester.pumpWidget(app(const TodayScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索与筛选'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '续签');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(find.text('下月续签'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('昨天的专注在长期记录里能展开查看，今日显示第 1 轮', (tester) async {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 10);
    final store = FocusStore(db);
    final before = await store.load(yesterday);
    final active = before
        .select(const FocusSubject('one', false, '归档样例', '复习'))
        .start(yesterday);
    await store.save(before, active, yesterday);
    await tester.pumpWidget(app(const FocusScreen()));
    await tester.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
    expect(find.text('今日 0 轮'), findsOneWidget);
    await tester.tap(find.byTooltip('专注记录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('累计 1 轮 · 25 分钟'), findsOneWidget);
    final day = find.text(
      DateUtilsHelper.formatDisplay(DateUtilsHelper.todayString(yesterday)),
    );
    await tester.ensureVisible(day);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(find.text('归档样例'), findsOneWidget);
    expect(find.textContaining('复习 25 分钟'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
