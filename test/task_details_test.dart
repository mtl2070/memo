import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/enums.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/goals/goal_detail_screen.dart';
import 'package:memo_app/screens/today/today_screen.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late DatabaseHelper database;
  late GoalRepository goals;
  late TaskRepository tasks;
  late String reading;
  late String writing;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    database = DatabaseHelper.forTesting(inMemoryDatabasePath);
    goals = GoalRepository(database);
    tasks = TaskRepository(database);
    reading = await goals.createGoal(name: '每月读书');
    writing = await goals.createGoal(name: '每周写作');
  });
  tearDown(() => database.close());

  Future<void> open(
    WidgetTester tester, {
    Widget home = const TodayScreen(),
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(database)],
        child: MaterialApp(theme: AppTheme.light(), home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('新建时可选择目标和填写备注，编辑换绑或清除后今日列表立即更新', (tester) async {
    await open(tester);
    await _tap(tester, find.byTooltip('新建待办'));
    await tester.enterText(find.byType(TextField).first, '整理摘录');
    await _tap(tester, find.byTooltip('所属目标'));
    await _tap(tester, find.text('每月读书'));
    await _tap(tester, find.byTooltip('备注'));
    await tester.enterText(find.byType(TextField).last, '保留原文\n标注页码');
    await _tap(tester, find.text('添加'));
    final saved = (await tasks.getAllTasks()).single;
    expect(saved.goalId, reading);
    expect(saved.description, '保留原文\n标注页码');
    expect(find.textContaining('每月读书'), findsOneWidget);

    await _tap(tester, find.text('整理摘录'));
    await _tap(tester, find.text('编辑'));
    await _tap(tester, find.byTooltip('所属目标'));
    await _tap(tester, find.text('每周写作'));
    await _tap(tester, find.text('保存'));
    expect((await tasks.getTaskById(saved.id))!.goalId, writing);
    expect(find.textContaining('每月读书'), findsNothing);
    expect(find.textContaining('每周写作'), findsOneWidget);

    await _tap(tester, find.text('整理摘录'));
    await _tap(tester, find.text('编辑'));
    await _tap(tester, find.byTooltip('清除所属目标'));
    await _tap(tester, find.text('保存'));
    expect((await tasks.getTaskById(saved.id))!.goalId, isNull);
    expect(find.textContaining('每周写作'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('从目标详情添加时预选当前目标，快捷保存和解绑都刷新关联待办', (tester) async {
    await open(tester, home: GoalDetailScreen(goalId: reading));
    final section = find.ancestor(
      of: find.text('关联待办'),
      matching: find.byType(Row),
    );
    await _tap(tester, find.descendant(of: section, matching: find.text('添加')));
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('每月读书'),
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).first, '阅读第一章');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect((await tasks.getTasksByGoalId(reading)).single.title, '阅读第一章');
    await _tap(tester, find.text('阅读第一章'));
    await _tap(tester, find.byTooltip('清除所属目标'));
    await _tap(tester, find.text('保存'));
    expect(find.text('暂无关联待办'), findsOneWidget);
    expect((await tasks.getAllTasks()).single.goalId, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('已移入回收站的目标不能选，退出选择和保存其他修改均保留旧关联，允许主动清除', (tester) async {
    final id = await tasks.createTask(title: '阅读第二章', goalId: reading);
    await goals.deleteGoal(reading);
    await open(tester);
    await _tap(tester, find.text('阅读第二章'));
    expect(find.textContaining('已保留关联'), findsOneWidget);
    await _tap(tester, find.text('编辑'));
    await _tap(tester, find.byTooltip('所属目标'));
    expect(find.text('每月读书'), findsNothing);
    expect(find.text('每周写作'), findsOneWidget);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.textContaining('已保留关联'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '阅读第三章');
    await _tap(tester, find.text('保存'));
    expect((await tasks.getTaskById(id))!.goalId, reading);
    await _tap(tester, find.text('阅读第三章'));
    await _tap(tester, find.text('编辑'));
    await _tap(tester, find.byTooltip('清除所属目标'));
    await _tap(tester, find.text('保存'));
    expect((await tasks.getTaskById(id))!.goalId, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final future in [false, true]) {
    testWidgets('${future ? "未来" : "今日"}待办详情展示日期、目标、优先级、标签和备注，支持直接编辑', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.reset);
      final id = await tasks.createTask(
        title: '准备书评',
        goalId: writing,
        description: '写下最有感触的一段',
        priority: TaskPriority.high,
        tags: ['学习', '笔记'],
        startDate: future ? '2099-03-15' : '2025-02-14',
        dueDate: '2099-03-20',
      );
      await open(tester);
      if (future) {
        await _tap(tester, find.byTooltip('未来待办（1 项）'));
        expect(find.textContaining('点击查看详情'), findsNothing);
      }
      await _tap(tester, find.text('准备书评'));
      final dialog = find.byType(AlertDialog);
      for (final value in [
        '每周写作',
        '优先级',
        '高',
        '标签',
        '学习 · 笔记',
        '备注',
        '写下最有感触的一段',
        '开始日期',
        future ? '2099年3月15日' : '2025年2月14日',
        '截止日期',
        '2099年3月20日',
        '创建时间',
        '更新时间',
        '暂无记录',
      ]) {
        expect(
          find.descendant(of: dialog, matching: find.text(value)),
          findsOneWidget,
        );
      }
      for (final hint in ['左滑', '长按']) {
        expect(
          find.descendant(of: dialog, matching: find.textContaining(hint)),
          findsNothing,
        );
      }
      await _tap(tester, find.text('编辑'));
      expect(dialog, findsNothing);
      await tester.enterText(find.byType(TextField).first, '完善书评');
      await _tap(tester, find.text('保存'));
      expect(find.text('完善书评'), findsOneWidget);
      expect(find.text('准备书评'), findsNothing);
      final edited = (await tasks.getTaskById(id))!;
      expect(edited.updatedAt, isNotNull);
      expect(edited.goalId, writing);
      expect(edited.completed, isFalse);
      await _tap(tester, find.text('完善书评'));
      for (final millis in [edited.createdAt, edited.updatedAt!]) {
        final time = DateUtilsHelper.formatDateTime(
          millis,
          includeSeconds: true,
        );
        expect(
          find.descendant(of: dialog, matching: find.text(time)),
          edited.createdAt ~/ 1000 == edited.updatedAt! ~/ 1000
              ? findsNWidgets(2)
              : findsOneWidget,
        );
      }
      expect(
        find.descendant(of: dialog, matching: find.text('暂无记录')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
