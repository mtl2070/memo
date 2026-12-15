import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:memo_app/core/enums.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/repositories/task_search_repository.dart';
import 'package:memo_app/screens/tasks/task_search_screen.dart';
import 'package:memo_app/utils/date_utils.dart';

class _DelayedSearch extends TaskSearchRepository {
  _DelayedSearch(super.db);
  final release = Completer<void>();
  Completer<void>? holdNext;
  int queries = 0;

  @override
  Future<List<SearchHit>> search({
    required String today,
    String keyword = '',
    SearchScope scope = SearchScope.all,
    SearchFilters filters = const SearchFilters(),
    int offset = 0,
    int limit = 40,
  }) async {
    queries++;
    final hold = holdNext;
    holdNext = null;
    final rows = await super.search(
      today: today,
      keyword: keyword,
      scope: scope,
      filters: filters,
      offset: offset,
      limit: limit,
    );
    if (keyword == '旧') await release.future;
    if (hold != null) await hold.future;
    return rows;
  }
}

void main() {
  const day = '2026-12-13';
  late DatabaseHelper db;
  late TaskRepository tasks;
  late TaskSearchRepository search;
  late GoalRepository goals;
  late HabitRepository habits;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = DatabaseHelper.forTesting(inMemoryDatabasePath);
    await db.database;
    search = TaskSearchRepository(db);
    tasks = TaskRepository(db);
    goals = GoalRepository(db);
    habits = HabitRepository(db);
  });
  tearDown(() => db.close());

  test('跨日期按名称、说明、所属目标和标签搜索，特殊符号按原文匹配', () async {
    final goal = await goals.createGoal(name: '备考', description: '冲刺');
    await habits.createHabit(goalId: goal, title: '背单词');
    final id = await tasks.createTask(
      title: "Read 50%_Joe's notes",
      description: '复习教材',
      goalId: goal,
      tags: ['外语', '课业'],
      startDate: '2099-03-01',
    );
    final past = await tasks.createTask(title: '已完成的作业');
    await tasks.setCompleted(past, true);
    await tasks.createTask(title: '无日期');

    Future<List<String>> ids({
      String key = '',
      SearchScope scope = SearchScope.all,
    }) async => (await search.search(
      today: day,
      keyword: key,
      scope: scope,
    )).map((e) => e.id).toList();
    expect(await ids(), hasLength(5));
    expect(await ids(key: '备考'), hasLength(3));
    expect(await ids(key: '背单词', scope: SearchScope.habits), hasLength(1));
    expect(await ids(key: '冲刺', scope: SearchScope.goals), [goal]);
    for (final key in ['read', "%_Joe's", '复习', '课业']) {
      expect(await ids(key: key), [id]);
    }
    expect(await ids(key: "' OR 1=1 --"), isEmpty);
    expect(await ids(scope: SearchScope.future), [id]);
    expect(await ids(scope: SearchScope.tasks), hasLength(3));
    expect(await ids(scope: SearchScope.open), hasLength(2));
    expect(await ids(scope: SearchScope.done), [past]);
    await tasks.setCompleted(id, true);
    expect(await ids(scope: SearchScope.future), isEmpty);
  });

  test('组合筛选按本地创建日或记录日期，首尾两天都包含，完成日不随当前时区推算', () async {
    final id = await goals.createGoal(name: '课程');
    final date = DateTime(2026, 12, 13);
    final next = DateTime(2026, 12, 14);
    final task = Task(
      id: 'a',
      title: '作业',
      tags: ['学习', '临时'],
      priority: TaskPriority.high,
      goalId: id,
      startDate: '2026-12-01',
      dueDate: '2026-12-02',
      completed: true,
      completedDate: '2026-12-04',
      completedAt: 1,
      createdAt: next.millisecondsSinceEpoch - 1,
    );
    await tasks.insertTask(task);
    await tasks.insertTask(
      Task(id: 'b', title: '其他', createdAt: next.millisecondsSinceEpoch),
    );
    final goal = (id: id, name: '课程');
    Future<List<String>> matches(
      SearchDate field,
      DateTime first,
      DateTime last,
    ) async {
      final hits = await search.search(
        today: day,
        scope: SearchScope.tasks,
        filters: SearchFilters(period: (field: field, start: first, end: last)),
      );
      return hits.map((e) => e.id).toList();
    }

    expect(await matches(SearchDate.created, date, date), ['a']);
    expect(await matches(SearchDate.created, date, next), ['b', 'a']);
    expect(await matches(SearchDate.start, DateTime(2026, 12), date), ['a']);
    expect(
      await matches(SearchDate.due, DateTime(2026, 12), DateTime(2026, 12, 2)),
      ['a'],
    );
    expect(await matches(SearchDate.completed, DateTime(2026, 12, 4), date), [
      'a',
    ]);
    expect(await matches(SearchDate.completed, date, next), isEmpty);
    final results = await search.search(
      today: day,
      filters: SearchFilters(
        tag: '临时',
        goal: goal,
        priority: TaskPriority.high,
      ),
    );
    expect(results.single.id, 'a');
    expect(results.single.tags, contains('学习'));
    expect(
      await search.search(
        today: day,
        filters: SearchFilters(
          goal: goal,
          tag: '临时',
          priority: TaskPriority.medium,
        ),
      ),
      isEmpty,
    );
  });

  test('检索和筛选选项排除回收站，已删除目标下独立保留的待办仍可查', () async {
    final goal = await goals.createGoal(name: '课程');
    await habits.createHabit(goalId: goal, title: '阅读');
    final active = await tasks.createTask(
      title: '保留',
      tags: ['保留'],
      goalId: goal,
    );
    final deleted = await tasks.createTask(title: '删除', tags: ['已删']);
    await tasks.deleteTask(deleted);
    await goals.deleteGoal(goal);
    final choices = await search.options();
    expect(choices.tags, ['保留']);
    expect(choices.goals, isEmpty);
    final item = (await search.search(today: day)).single;
    expect(item.id, active);
    expect(item.goalName, isNull);
  });

  test('同一时间创建的结果分批读取不重复不遗漏', () async {
    for (var i = 0; i < 85; i++) {
      await tasks.insertTask(Task(id: 'id-$i', title: '同名', createdAt: 1));
    }
    final items = <SearchHit>[];
    for (final offset in [0, 40, 80]) {
      final page = await search.search(today: day, offset: offset);
      expect(page, hasLength(offset < 80 ? 40 : 5));
      items.addAll(page);
    }
    expect(items.map((e) => e.id).toSet(), hasLength(85));
  });

  testWidgets('窄屏中较慢的旧结果不会覆盖新查询，跨天后按原条件刷新', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final delayed = _DelayedSearch(db);
    await tasks.createTask(title: '旧项目');
    await tasks.createTask(title: '新事项');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          taskSearchRepositoryProvider.overrideWithValue(delayed),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const TaskSearchScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final text in ['旧', '新']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }
    expect(delayed.queries, 3);
    delayed.release.complete();
    await tester.pumpAndSettle();
    expect(find.text('新事项'), findsOneWidget);
    expect(find.text('旧项目'), findsNothing);
    await tasks.createTask(title: '新的一天');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TaskSearchScreen)),
      listen: false,
    );
    container.read(dayRevisionProvider.notifier).state++;
    await tester.pumpAndSettle();
    expect(find.text('新的一天'), findsOneWidget);
    expect(find.text('旧项目'), findsNothing);
    expect(delayed.queries, 4);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('空结果下拉沿用关键词、范围和筛选，刷新失败保留结果，过时的刷新不会覆盖新查询', (tester) async {
    final delayed = _DelayedSearch(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [taskSearchRepositoryProvider.overrideWithValue(delayed)],
        child: const MaterialApp(home: TaskSearchScreen()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> pull() async {
      await tester.drag(find.byType(ListView), const Offset(0, 420));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }

    await tester.enterText(find.byType(TextField), '阅读');
    await tester.pump(const Duration(milliseconds: 300));
    await tap(find.text('未完成'));
    await tap(find.byTooltip('筛选'));
    await tap(find.byType(DropdownButton<TaskPriority>));
    await tap(find.text('高').last);
    await tap(find.text('应用筛选'));
    expect(find.text('没有符合条件的结果'), findsOneWidget);

    await tasks.createTask(title: '阅读笔记', priority: TaskPriority.high);
    await tasks.createTask(title: '阅读课文', priority: TaskPriority.medium);
    await tasks.createTask(title: '复习资料', priority: TaskPriority.high);
    final done = await tasks.createTask(
      title: '阅读例题',
      priority: TaskPriority.high,
    );
    await tasks.setCompleted(done, true);
    await pull();
    await tester.pumpAndSettle();
    expect(find.text('阅读笔记'), findsOneWidget);
    expect(find.text('阅读课文'), findsNothing);
    expect(find.text('复习资料'), findsNothing);
    expect(find.text('阅读例题'), findsNothing);

    final failure = delayed.holdNext = Completer<void>();
    await pull();
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    expect(find.text('阅读笔记'), findsOneWidget);
    failure.completeError(StateError('测试查询失败'));
    await tester.pumpAndSettle();
    expect(find.textContaining('刷新搜索结果失败'), findsOneWidget);
    expect(find.text('阅读笔记'), findsOneWidget);

    final stale = delayed.holdNext = Completer<void>();
    await pull();
    await tester.enterText(find.byType(TextField), '复习');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('复习资料'), findsOneWidget);
    stale.complete();
    await tester.pumpAndSettle();
    expect(find.text('阅读笔记'), findsNothing);
    expect(find.text('复习资料'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('搜索下拉可替换正在加载的旧分页，并保留已浏览范围', (tester) async {
    final delayed = _DelayedSearch(db);
    Future<void> insert(int i) =>
        tasks.insertTask(Task(id: 'item-$i', title: '记录$i', createdAt: i));
    for (var i = 1; i <= 42; i++) {
      await insert(i);
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [taskSearchRepositoryProvider.overrideWithValue(delayed)],
        child: const MaterialApp(home: TaskSearchScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final list = find.byType(ListView);
    final vertical = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    final more = find.text('加载更多');
    Future<void> pull() async {
      tester.widget<ListView>(list).controller!.jumpTo(0);
      await tester.pump();
      await tester.drag(list, const Offset(0, 420));
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(more, 460, scrollable: vertical);
    final oldPage = delayed.holdNext = Completer<void>();
    await tester.tap(more);
    await tester.pump();
    await insert(43);
    await pull();
    oldPage.complete();
    await tester.pumpAndSettle();
    expect(find.text('记录43'), findsOneWidget);
    await tester.scrollUntilVisible(more, 460, scrollable: vertical);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await insert(44);
    await pull();
    expect(find.text('记录44'), findsOneWidget);
    await tester.scrollUntilVisible(more, 460, scrollable: vertical);
    expect(find.text('记录2'), findsOneWidget);
    expect(find.text('记录1'), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('记录1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('小屏滚轮选择开始日期范围，支持同日、取消、日期校验和单独清除范围', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final today = DateUtilsHelper.todayString(now);
    for (final offset in [-1, 0, 1]) {
      await tasks.createTask(
        title: '记录 $offset',
        priority: TaskPriority.high,
        startDate: DateUtilsHelper.todayString(
          DateTime(now.year, now.month, now.day + offset),
        ),
      );
    }
    await tasks.createTask(title: '普通事项', startDate: today);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TaskSearchScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> selectLaterYear(double distance) async {
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      // The test app uses the default English month/day/year order.
      await tester.drag(
        find.byType(CupertinoPicker).last,
        Offset(0, -distance),
      );
      await tester.pumpAndSettle();
      await tap(find.text('确定'));
    }

    await tap(find.byTooltip('筛选'));
    await tap(find.byType(DropdownButton<TaskPriority>));
    await tap(find.text('高').last);
    await tap(find.byType(DropdownButton<SearchDate>));
    await tap(find.text('开始日期').last);
    await tap(find.text('从'));
    await tap(find.text('取消'));
    expect(find.text('清除日期范围'), findsNothing);
    await tap(find.text('从'));
    await tap(find.text('确定'));
    await tap(find.text('应用筛选'));
    expect(find.textContaining('开始日期 $today'), findsOneWidget);
    expect(find.text('记录 0'), findsOneWidget);
    expect(find.text('记录 1'), findsNothing);
    expect(find.text('记录 -1'), findsNothing);
    expect(find.text('普通事项'), findsNothing);

    await tap(find.byTooltip('筛选'));
    await tap(find.text('至'));
    await selectLaterYear(52);
    await tap(find.text('应用筛选'));
    expect(find.textContaining('开始日期 $today 至 '), findsOneWidget);
    expect(find.text('记录 0'), findsOneWidget);
    expect(find.text('记录 1'), findsOneWidget);
    expect(find.text('记录 -1'), findsNothing);

    await tap(find.byTooltip('筛选'));
    await tap(find.text('从'));
    await selectLaterYear(160);
    expect(find.text('结束日期不能早于开始日期').hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '应用筛选'))
          .onPressed,
      isNull,
    );
    await tap(find.text('清除日期范围'));
    await tap(find.text('应用筛选'));
    expect(find.text('记录 -1'), findsOneWidget);
    expect(find.text('普通事项'), findsNothing);
    await tap(find.text('清空筛选'));
    expect(find.text('普通事项'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('搜索页可筛选、清空、勾选、编辑，并从习惯进入所属目标再返回', (tester) async {
    final goal = await goals.createGoal(name: '目标 A');
    await habits.createHabit(goalId: goal, title: '每天阅读');
    final id = await tasks.createTask(
      title: '读一本书',
      priority: TaskPriority.high,
      tags: ['阅读'],
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const TaskSearchScreen(),
                ),
              ),
              child: const Text('搜索'),
            ),
          ),
        ),
        GoRoute(
          path: '/goals/:id',
          builder: (context, state) => Scaffold(
            appBar: AppBar(),
            body: Text('详情 ${state.pathParameters['id']}'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('搜索'));
    await tap(find.text('每天阅读'));
    expect(find.text('详情 $goal'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('筛选'));
    await tap(find.byType(DropdownButton<TaskPriority>));
    await tap(find.text('高').last);
    await tap(find.text('应用筛选'));
    expect(find.text('每天阅读'), findsNothing);
    expect(find.text('读一本书'), findsOneWidget);
    await tap(find.text('清空筛选'));
    await tap(find.text('未完成'));
    await tap(find.byType(Checkbox));
    expect(find.text('没有符合条件的结果'), findsOneWidget);
    expect((await tasks.getTaskById(id))!.completed, isTrue);
    await tap(find.text('已完成'));
    await tap(find.byType(Checkbox));
    expect((await tasks.getTaskById(id))!.completed, isFalse);
    await tap(find.text('全部'));
    await tester.enterText(find.byType(TextField), '一本');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tap(find.text('读一本书'));
    await tester.enterText(find.widgetWithText(TextField, '待办名称'), '阅读随笔');
    await tap(find.text('保存'));
    expect(find.text('没有符合条件的结果'), findsOneWidget);
    await tap(find.byTooltip('清空关键词'));
    expect(find.text('阅读随笔'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
