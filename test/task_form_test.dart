import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/enums.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/tasks/tasks_screen.dart';
import 'package:memo_app/screens/today/today_screen.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryTasks extends TaskRepository {
  _MemoryTasks() : super(DatabaseHelper.forTesting(':memory:'));

  Task? saved;
  int updates = 0;
  bool failInsert = false;

  @override
  Future<List<Task>> getAllTasks({bool? completed}) async => [?saved];

  @override
  Future<void> insertTask(Task task) async {
    if (failInsert) throw StateError('写入异常');
    saved = task;
  }

  @override
  Future<void> updateTask(Task task) async {
    updates++;
    saved = task;
  }

  @override
  Future<Task?> getTaskById(String id) async => saved?.id == id ? saved : null;
}

class _GoalReads extends Fake implements GoalRepository {
  int reads = 0;

  @override
  Future<List<Goal>> getAllGoals() async {
    reads++;
    return [];
  }

  @override
  Future<Goal?> getGoalById(String id) async {
    reads++;
    return null;
  }
}

Widget _app(_MemoryTasks tasks, {GoalRepository? goals, Widget? home}) {
  return ProviderScope(
    overrides: [
      taskRepositoryProvider.overrideWithValue(tasks),
      if (goals != null) goalRepositoryProvider.overrideWithValue(goals),
      futureTasksProvider.overrideWith((_, day) async {
        final task = tasks.saved;
        return [
          if (task != null &&
              task.startDate != null &&
              task.startDate!.compareTo(day) > 0)
            task,
        ];
      }),
      todaySummaryProvider.overrideWith((_, day) async {
        final task = tasks.saved;
        final items = [
          if (task != null &&
              (task.startDate == null || task.startDate!.compareTo(day) <= 0))
            TodayItem(
              id: task.id,
              title: task.title,
              isHabit: false,
              completed: false,
            ),
        ];
        return TodaySummary(items: items, completed: 0, total: items.length);
      }),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      home: home ?? const TodayScreen(),
    ),
  );
}

void main() {
  testWidgets('从规划新建默认当天开始，确认写入后只回调一次，取消、失败和编辑不回调', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tasks = _MemoryTasks();
    final created = <TodayItem>[];
    const planDate = '2099-06-08';
    final home = Scaffold(
      body: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => showTaskForm(
            context,
            ref,
            planDate: planDate,
            task: tasks.saved,
            onCreated: created.add,
          ),
          child: const Text('打开'),
        ),
      ),
    );
    await tester.pumpWidget(_app(tasks, home: home));

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('打开'));
    await tap(find.byTooltip('开始日期'));
    final picker = tester.widget<CupertinoDatePicker>(
      find.byType(CupertinoDatePicker),
    );
    expect(picker.initialDateTime, DateTime.parse(planDate));
    expect(picker.maximumDate, DateTime.parse(planDate));
    expect(picker.minimumDate!.isBefore(DateTime.parse(planDate)), isTrue);
    await tap(find.text('取消'));
    await tap(find.byTooltip('取消'));
    expect(created, isEmpty);
    expect(tasks.saved, isNull);

    await tap(find.text('打开'));
    await tester.enterText(find.byType(TextField), '  准备演讲  ');
    tasks.failInsert = true;
    await tap(find.text('添加'));
    expect(created, isEmpty);
    expect(tasks.saved, isNull);
    tasks.failInsert = false;
    await tap(find.text('添加'));
    final result = created.single;
    expect(result.id, tasks.saved!.id);
    expect(result.title, '准备演讲');
    expect(result.startDate, planDate);
    expect(tasks.saved!.startDate, planDate);
    expect(result.completed || result.isHabit, isFalse);

    await tap(find.text('打开'));
    await tester.enterText(find.byType(TextField), '修改演讲');
    await tap(find.text('保存'));
    expect(tasks.saved!.title, '修改演讲');
    expect(created, hasLength(1));

    tasks.saved = null;
    await tap(find.text('打开'));
    await tap(find.byTooltip('清除开始日期'));
    await tester.enterText(find.byType(TextField), '立即处理');
    await tap(find.text('添加'));
    expect(created, hasLength(2));
    expect(created.last.startDate, isNull);
    expect(tasks.saved!.startDate, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('小屏键盘弹出时可直接保存，缺少标题时能回到错误位置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    final tasks = _MemoryTasks();
    await tester.pumpWidget(_app(tasks));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建待办'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    final create = find.text('添加');
    expect(tester.getBottomRight(create).dy, lessThanOrEqualTo(360));
    await tester.tap(find.byTooltip('备注'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '带上资料');
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(tasks.saved, isNull);
    expect(find.text('请输入待办名称').hitTestable(), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '参加读书会');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(tasks.saved!.title, '参加读书会');
    expect(tasks.saved!.description, '带上资料');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('横屏键盘下可快捷保存，写入失败时提示可见并允许重试', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.reset);
    final tasks = _MemoryTasks()..failInsert = true;
    await tester.pumpWidget(_app(tasks));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建待办'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 210);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '确认预订');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tasks.saved, isNull);
    expect(find.textContaining('保存失败').hitTestable(), findsOneWidget);
    expect(find.text('添加').hitTestable(), findsOneWidget);
    tasks.failInsert = false;
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(tasks.saved!.title, '确认预订');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('viewing or saving an unchanged task skips the update', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final original = Task(
      id: 'existing',
      title: ' 备课 ',
      description: '  保留原有空格\n与换行  ',
      tags: ['课件,教材'],
      createdAt: 1,
    );
    final tasks = _MemoryTasks()..saved = original;
    await tester.pumpWidget(_app(tasks));
    await tester.pumpAndSettle();

    Future<void> edit() async {
      await tester.drag(find.text(original.title), const Offset(-140, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑'));
      await tester.pumpAndSettle();
    }

    for (final action in [find.byTooltip('取消'), find.text('保存')]) {
      await edit();
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(tasks.saved, same(original));
    }

    await edit();
    await tester.enterText(find.byType(TextField).first, '临时修改');
    await tester.enterText(find.byType(TextField).first, original.title);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(tasks.saved, same(original));
    expect(tasks.updates, 0);

    await edit();
    await tester.enterText(find.byType(TextField).first, '准备第二节课');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tasks.saved!.title, '准备第二节课');
    expect(tasks.updates, 1);
    expect(tasks.saved!.tags, original.tags);
    expect(tasks.saved!.description, original.description);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'editing a future start date moves the task to today and closes the entry point',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tasks = _MemoryTasks()
        ..saved = Task(
          id: 'future',
          title: '准备资料',
          startDate: '2099-01-02',
          dueDate: '2099-01-01',
          createdAt: 1,
        );
      await tester.pumpWidget(_app(tasks));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('未来待办（1 项）'));
      await tester.pumpAndSettle();
      await tester.drag(find.text('准备资料'), const Offset(-120, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑'));
      await tester.pumpAndSettle();
      expect(find.textContaining('进入今日'), findsOneWidget);
      expect(find.text('截止日期不能早于开始日期'), findsOneWidget);
      await tester.tap(find.byTooltip('备注'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('截止日期不能早于开始日期').hitTestable(), findsOneWidget);
      expect(tasks.updates, 0);
      await tester.ensureVisible(find.byTooltip('清除开始日期'));
      await tester.tap(find.byTooltip('清除开始日期'));
      await tester.pump();
      expect(find.text('截止日期不能早于开始日期'), findsNothing);
      await tester.ensureVisible(find.text('保存'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('没有未来待办'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('未来待办（1 项）'), findsNothing);
      expect(find.text('准备资料'), findsOneWidget);
      expect(tasks.saved!.dueDate, '2099-01-01');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('窄屏下选择优先级、输入中英文分隔标签和多行备注，收起后可修改和清除', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    final tasks = _MemoryTasks();
    await tester.pumpWidget(_app(tasks));
    await tester.pumpAndSettle();

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('新建待办'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    for (final label in ['开始日期', '截止日期', '所属目标', '优先级', '标签', '备注']) {
      expect(find.byTooltip(label).hitTestable(), findsOneWidget);
    }
    await tester.enterText(find.byType(TextField), '学习计划');
    await tap(find.byTooltip('优先级'));
    await tap(find.text('高优先级'));
    await tap(find.byTooltip('标签'));
    await tester.enterText(find.byType(TextField).last, '阅读, 写作，练习');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tap(find.byTooltip('备注'));
    const note = '阅读教材\n制定学习计划\n整理摘录，保留出处和详细页码';
    await tester.enterText(find.byType(TextField).last, note);
    await tap(find.byTooltip('收起备注'));
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text(note), findsOneWidget);
    expect(find.text('阅读, 写作，练习'), findsOneWidget);
    expect(find.text('高优先级'), findsOneWidget);
    expect(tester.getBottomRight(find.text('添加')).dy, lessThanOrEqualTo(250));
    await tap(find.text('添加'));
    expect(tasks.saved!.tags, ['阅读', '写作', '练习']);
    expect(tasks.saved!.description, note);
    expect(tasks.saved!.priority, TaskPriority.high);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.drag(find.text('学习计划'), const Offset(-140, 0));
    await tester.pumpAndSettle();
    await tap(find.byTooltip('编辑'));
    await tap(find.text(note));
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      note,
    );
    await tap(find.byTooltip('收起备注'));
    for (final label in ['标签', '备注', '优先级']) {
      await tap(find.byTooltip('清除$label'));
    }
    await tap(find.text('保存'));
    expect(tasks.saved!.priority, TaskPriority.medium);
    expect(tasks.saved!.description, isEmpty);
    expect(tasks.saved!.tags, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick entry and optional dates work from the task form', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tasks = _MemoryTasks();
    final goals = _GoalReads();
    await tester.pumpWidget(_app(tasks, goals: goals));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建待办'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '交作业');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tasks.saved!.title, '交作业');
    expect(tasks.saved!.startDate, isNull);
    expect(tasks.saved!.dueDate, isNull);
    expect(tasks.saved!.goalId, isNull);
    expect(goals.reads, 0);

    Future<void> edit() async {
      await tester.drag(find.text('交作业'), const Offset(-140, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑'));
      await tester.pumpAndSettle();
    }

    await edit();
    for (final field in ['开始日期', '截止日期']) {
      await tester.ensureVisible(find.byTooltip(field));
      await tester.tap(find.byTooltip(field));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final today = DateUtilsHelper.todayString();
    expect(tasks.saved!.startDate, today);
    expect(tasks.saved!.dueDate, today);

    await edit();
    await tester.ensureVisible(find.byTooltip('清除开始日期'));
    await tester.tap(find.byTooltip('清除开始日期'));
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(tasks.saved!.startDate, isNull);
    expect(tasks.saved!.dueDate, today);
    expect(goals.reads, 0);
    await edit();
    await tester.tap(find.byTooltip('所属目标'));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂无可选目标'), findsOneWidget);
    expect(goals.reads, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
