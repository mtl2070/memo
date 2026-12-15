import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/enums.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/day_plan.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/plan_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/today/completed_screen.dart';
import 'package:memo_app/screens/today/plan_timeline.dart';
import 'package:memo_app/screens/today/today_screen.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late DatabaseHelper db;
  late PlanRepository repo;
  late TaskRepository tasks;
  late String today;
  late String a;
  late String b;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = DatabaseHelper.forTesting(inMemoryDatabasePath);
    repo = PlanRepository(db);
    tasks = TaskRepository(db);
    today = DateUtilsHelper.todayString();
    a = await tasks.createTask(title: '整理笔记');
    b = await tasks.createTask(title: '听课');
  });
  tearDown(() => db.close());

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    double width = 390,
    double scale = 1,
    DateTime Function() clock = DateTime.now,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: TodayScreen(clock: clock),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('规划'));
    expect(find.byType(PlanTimeline), findsOneWidget);
  }

  Future<void> scrollMorning(WidgetTester tester) async {
    final timeline = tester.widget<PlanTimeline>(find.byType(PlanTimeline));
    timeline.controller.jumpTo(PlanTimeline.y(480));
    await tester.pumpAndSettle();
  }

  Offset morningPoint(WidgetTester tester) {
    final target = find.byType(PlanTimeline);
    final top =
        tester.getTopLeft(target).dy +
        tester.widget<PlanTimeline>(target).topInset;
    // 当前可见区域从 08:00 开始，选取 09:05 的空位。
    return Offset(170, top + PlanTimeline.y(545) - PlanTimeline.y(480));
  }

  Future<void> longDrag(
    WidgetTester tester,
    Finder source,
    Offset target,
  ) async {
    final gesture = await tester.startGesture(tester.getCenter(source));
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveTo(target);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  String day(int offset) => DateUtilsHelper.todayString(
    DateUtils.addDaysToDate(DateTime.parse(today), offset),
  );

  PlanTimeline timeline(WidgetTester tester) =>
      tester.widget<PlanTimeline>(find.byType(PlanTimeline));

  testWidgets('浏览明晚后，＋和收纳盒都就近选用可见空档', (tester) async {
    final tomorrow = day(1);
    await repo.saveDay(tomorrow, [
      const PlanBlock(480, 540, name: '早课'),
      const PlanBlock(1110, 1200, name: '训练'),
    ]);
    await open(tester);
    await tap(tester, find.byTooltip('后一天'));
    timeline(tester).controller.jumpTo(PlanTimeline.y(17 * 60));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('新建时间段'));
    expect(find.widgetWithText(FilledButton, '20:00'), findsOneWidget);
    await tap(tester, find.text('取消'));
    await tap(tester, find.byTooltip('未安排（2 项）'));
    await tap(tester, find.text('整理笔记'));
    await tap(tester, find.text('保存'));
    final slot = (await repo.loadSavedDay(tomorrow)).last;
    expect(slot.start, 1200);
    expect(slot.keys, ['t:$a']);
    expect(
      find.byKey(const ValueKey('plan-block-1200')).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  test('深夜向前就近找空档，不回绕到零点，也不跨天或重叠', () {
    const evening = [PlanBlock(1320, 1440)];
    final slot = PlanBlock.nearView(evening, 1380, 1440)!;
    expect((slot.start, slot.end), (1260, 1320));
    expect(slot.issue(evening), isNull);
    expect(PlanBlock.nearView([], 1439, 1440)!.range, '23:45–24:00');
    expect(PlanBlock.nearView([const PlanBlock(0, 1440)], 900, 1200), isNull);
  });

  testWidgets('空清单也可新建待办，自动选中并关联规划日，不影响今日', (tester) async {
    await tasks.setCompleted(a, true);
    await tasks.setCompleted(b, true);
    await open(tester, width: 320);
    await tap(tester, find.byTooltip('后一天'));
    await tap(tester, find.byTooltip('新建时间段'));
    await tester.enterText(find.byType(TextField), '晨间');
    await tap(tester, find.byTooltip('新建待办'));
    await tap(tester, find.byTooltip('取消'));
    expect(await tasks.getFutureTasks(today), isEmpty);
    expect(find.text('晨间'), findsOneWidget);
    await tap(tester, find.byTooltip('新建待办'));
    await tester.enterText(find.widgetWithText(TextField, '待办名称'), '检查邮件');
    await tap(tester, find.text('添加'));
    final created = (await tasks.getFutureTasks(today)).single;
    expect((created.title, created.startDate), ('检查邮件', day(1)));
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    expect(await repo.loadSavedDay(day(1)), isEmpty);
    await tap(tester, find.text('保存'));
    final block = (await repo.loadSavedDay(day(1))).single;
    expect(block.name, '晨间');
    expect(block.keys, ['t:${created.id}']);
    expect(find.byIcon(Icons.inbox_outlined), findsNothing);
    await tap(tester, find.byTooltip('待办'));
    expect(find.text('检查邮件'), findsNothing);
    expect(find.byTooltip('未来待办（1 项）'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('编辑已有时段时添加待办，取消时段只保留已创建的待办', (tester) async {
    final tomorrow = day(1);
    await repo.saveDay(tomorrow, [
      PlanBlock(480, 540, name: '读书', keys: ['t:$a']),
    ]);
    await open(tester);
    await tap(tester, find.byTooltip('后一天'));
    await tap(tester, find.text('读书'));
    await tap(tester, find.byTooltip('新建待办'));
    await tester.enterText(find.widgetWithText(TextField, '待办名称'), '归还图书');
    await tap(tester, find.text('添加'));
    await tap(tester, find.text('取消'));
    final created = (await tasks.getFutureTasks(today)).single;
    expect((await repo.loadSavedDay(tomorrow)).single.keys, ['t:$a']);
    expect(timeline(tester).items['t:${created.id}']?.title, '归还图书');
    expect(find.byTooltip('未安排（2 项）'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('今日提前完成，明天保留划线标题，可取消移除或单独释放时间', (tester) async {
    final tomorrow = day(1);
    await repo.saveDay(tomorrow, [
      PlanBlock(480, 540, keys: ['t:$a']),
    ]);
    await open(tester);
    await tap(tester, find.byTooltip('后一天'));
    await tap(tester, find.byTooltip('待办'));
    final row = find
        .ancestor(of: find.text('整理笔记'), matching: find.byType(Row))
        .first;
    await tap(
      tester,
      find.descendant(of: row, matching: find.byType(Checkbox)),
    );
    await tap(tester, find.byTooltip('规划'));
    expect(find.text('自由安排'), findsNothing);
    expect(
      tester.widget<Text>(find.text('整理笔记')).style?.decoration,
      TextDecoration.lineThrough,
    );
    expect(find.byTooltip('未安排（1 项）'), findsOneWidget);
    final remove = find.byTooltip('移除「整理笔记」的安排');
    await tap(tester, remove);
    await tap(tester, find.text('取消'));
    expect((await repo.loadSavedDay(tomorrow)).single.keys, ['t:$a']);
    await tap(tester, remove);
    await tap(tester, find.text('移除'));
    expect(await repo.loadSavedDay(tomorrow), isEmpty);
    expect((await tasks.getTaskById(a))!.completedDate, today);
    expect(await tasks.countTodayTasksCompletedOn(tomorrow), 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('跨到执行日，提前完成项只能移除安排，多项时保留时段及其他关联', (tester) async {
    final tomorrow = day(1);
    await tasks.setCompleted(a, true);
    await repo.saveDay(tomorrow, [
      PlanBlock(480, 510, name: '学习', keys: ['t:$b', 't:$a']),
      PlanBlock(540, 630, keys: ['t:$a', 't:$b']),
    ]);
    await open(tester, clock: () => DateTime.parse('${tomorrow}T08:00'));
    final remove = find.byTooltip('移除「整理笔记」的安排');
    expect(remove, findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
    await tap(tester, find.text('1/2'));
    await tap(
      tester,
      find.descendant(of: find.byType(BottomSheet), matching: remove),
    );
    await tap(tester, find.text('移除'));
    final blocks = await repo.loadSavedDay(tomorrow);
    expect(blocks.first.name, '学习');
    expect(blocks.first.keys, ['t:$b']);
    expect(blocks.last.keys, ['t:$a', 't:$b']);
    expect((await tasks.getTaskById(a))!.completedDate, today);
    expect((await tasks.getTaskById(b))!.completed, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('明天仅列出可安排事项，新增和移动独立保存，待办始终是今天', (tester) async {
    final tomorrow = day(1);
    await tasks.setCompleted(b, true);
    final future = await tasks.createTask(title: '新课', startDate: tomorrow);
    await tasks.createTask(title: '后天才开始', startDate: day(2));
    final goal = await GoalRepository(db).createGoal(name: '练习');
    final habits = HabitRepository(db);
    final habit = await habits.createHabit(
      goalId: goal,
      title: '明天练琴',
      type: HabitType.custom,
      weekdays: [DateTime.parse(tomorrow).weekday],
    );
    await habits.createHabit(
      goalId: goal,
      title: '今天跑步',
      type: HabitType.custom,
      weekdays: [DateTime.parse(today).weekday],
    );
    await repo.saveDay(today, [const PlanBlock(480, 540, name: '今天的安排')]);
    await open(tester);
    await tap(tester, find.byTooltip('后一天'));
    expect(
      find.text(DateUtilsHelper.formatDisplay(tomorrow, omitCurrentYear: true)),
      findsOneWidget,
    );
    expect(timeline(tester).now, isNull);
    expect(
      timeline(tester).items.keys,
      unorderedEquals(['t:$a', 't:$future', 'h:$habit']),
    );
    expect(find.byTooltip('未安排（3 项）'), findsOneWidget);
    await tap(tester, find.byTooltip('新建时间段'));
    await tester.enterText(find.byType(TextField), '预习');
    await tap(tester, find.text('新课'));
    await tap(tester, find.text('保存'));
    final block = find.byKey(const ValueKey('plan-block-480'));
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).onChanged, isNull);
    await longDrag(
      tester,
      block,
      tester.getCenter(block) + const Offset(0, 60),
    );
    final saved = (await repo.loadSavedDay(tomorrow)).single;
    expect((saved.start, saved.name), (510, '预习'));
    expect(saved.keys, ['t:$future']);
    expect((await repo.loadSavedDay(today)).single.name, '今天的安排');

    await tap(tester, find.byTooltip('待办'));
    expect(find.byTooltip('后一天'), findsNothing);
    expect(find.byTooltip('选择规划日期'), findsNothing);
    expect(find.text(DateUtilsHelper.formatMonthDay(today)), findsOneWidget);
    expect(find.text('新课'), findsNothing);
    expect(find.text('今天跑步'), findsOneWidget);
    expect(find.byTooltip('未来待办（2 项）'), findsOneWidget);
    final row = find
        .ancestor(of: find.text('整理笔记'), matching: find.byType(Row))
        .first;
    await tap(
      tester,
      find.descendant(of: row, matching: find.byType(Checkbox)),
    );
    await tap(tester, find.byTooltip('规划'));
    expect(find.text('预习'), findsOneWidget);
    expect(
      timeline(tester).items.keys,
      unorderedEquals(['t:$future', 'h:$habit']),
    );
    await tap(tester, find.byTooltip('回到现在'));
    expect(timeline(tester).now, isNotNull);
    expect(find.text('今天的安排'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('提前套用模板并调整，清单不能提前打卡，跨天后原安排可直接完成', (tester) async {
    final target = DateTime.parse(today);
    var clock = DateTime(target.year, target.month, target.day - 1, 23, 59, 45);
    final goal = await GoalRepository(db).createGoal(name: '练习');
    final habits = HabitRepository(db);
    final habit = await habits.createHabit(goalId: goal, title: '读书');
    await repo.saveTemplate(
      PlanTemplate(
        '常规模板',
        const [PlanBlock(540, 600, name: '自习')],
        {target.weekday},
      ),
    );
    await open(tester, clock: () => clock);
    await tap(tester, find.byTooltip('后一天'));
    await tap(tester, find.text('自习'));
    await tester.enterText(find.byType(TextField), '复习');
    await tap(tester, find.text('读书'));
    await tap(tester, find.text('听课'));
    await tap(tester, find.text('保存'));
    final saved = (await repo.loadSavedDay(today)).single;
    expect(saved.keys, unorderedEquals(['t:$b', 'h:$habit']));
    await tap(tester, find.text('0/2'));
    final rows = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(rows, hasLength(2));
    expect(rows.every((row) => row.onChanged == null), isTrue);
    await tap(tester, find.text('读书'));
    expect(await habits.countCompletionsOn(today), 0);
    expect(await habits.countCompletionsOn(day(-1)), 0);
    expect((await tasks.getTaskById(b))!.completed, isFalse);
    clock = DateTime(target.year, target.month, target.day, 8, 30);
    await tester.pump(const Duration(seconds: 17));
    await tester.pumpAndSettle();
    await tap(tester, find.text('读书'));
    expect(await habits.countCompletionsOn(today), 1);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(timeline(tester).now, 510);
    expect(find.text(DateUtilsHelper.formatMonthDay(today)), findsOneWidget);
    expect(find.text('复习'), findsOneWidget);
    expect((await repo.templates()).single.blocks.single.name, '自习');
    expect(find.text('1/2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final advance in [true, false]) {
    testWidgets('编辑时跨天，${advance ? '提前打开的明天可继续保存' : '已过期的今天保留草稿并提示'}', (
      tester,
    ) async {
      var clock = DateTime(2031, 12, 31, 23, 59, 45);
      await open(tester, clock: () => clock);
      if (advance) await tap(tester, find.byTooltip('后一天'));
      await tap(tester, find.byTooltip('新建时间段'));
      await tester.enterText(find.byType(TextField), '新年计划');
      clock = DateTime(2032, 1, 1, 7);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      await tap(tester, find.text('保存'));
      expect(await repo.loadSavedDay('2031-12-31'), isEmpty);
      final saved = await repo.loadSavedDay('2032-01-01');
      if (advance) {
        expect(saved.single.name, '新年计划');
        expect(find.byType(TextField), findsNothing);
      } else {
        expect(saved, isEmpty);
        expect(find.textContaining('已跨天'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '新年计划',
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('明天手动套用与清空只影响明天，重新打开后仍为空', (tester) async {
    final tomorrow = day(1);
    final label = DateUtilsHelper.formatDisplay(
      tomorrow,
      omitCurrentYear: true,
    );
    await repo.saveDay(today, [const PlanBlock(600, 660, name: '今天的课')]);
    await repo.saveTemplate(
      PlanTemplate(
        '晨间',
        const [PlanBlock(420, 480, name: '早餐')],
        {DateTime.parse(tomorrow).weekday},
      ),
    );
    await repo.saveTemplate(
      const PlanTemplate('午间', [PlanBlock(720, 780, name: '午餐')], {}),
    );
    await open(tester);
    await tap(tester, find.byTooltip('后一天'));
    expect(find.text('早餐'), findsOneWidget);
    await tap(tester, find.byTooltip('时间模板'));
    expect(find.text('将$label存为模板'), findsOneWidget);
    final tile = find.ancestor(
      of: find.text('午间'),
      matching: find.byType(ListTile),
    );
    await tap(tester, find.descendant(of: tile, matching: find.text('套用')));
    expect(find.textContaining('$label的时间段'), findsOneWidget);
    await tap(tester, find.text('替换'));
    expect((await repo.loadSavedDay(tomorrow)).single.name, '午餐');
    await tap(tester, find.byTooltip('时间模板'));
    await tap(tester, find.text('清空$label的规划'));
    await tap(tester, find.text('清空'));
    await tap(tester, find.byTooltip('前一天'));
    expect(find.text('今天的课'), findsOneWidget);
    await tap(tester, find.byTooltip('后一天'));
    expect(timeline(tester).blocks, isEmpty);
    expect(await repo.loadDay(tomorrow), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('跨年选日用底部滚轮，窄屏大字号下前后切换，历史只读且不补写', (tester) async {
    await tasks.createTask(title: '未来', startDate: '2032-01-01');
    await repo.saveDay('2031-12-30', [
      PlanBlock(540, 600, name: '以往安排', keys: ['t:$a']),
    ]);
    await repo.saveTemplate(
      PlanTemplate(
        '旧日',
        const [PlanBlock(420, 480, name: '晨跑')],
        {DateTime(2031, 12, 29).weekday},
      ),
    );
    await open(
      tester,
      width: 320,
      scale: 1.5,
      clock: () => DateTime(2031, 12, 31, 21),
    );
    await tap(tester, find.byTooltip('后一天'));
    expect(find.text('2032年1月1日'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tap(tester, find.byTooltip('更多操作'));
    expect(find.text('未来待办（1 项）'), findsOneWidget);
    await tap(tester, find.text('已完成'));
    expect(find.byType(CompletedScreen), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    expect(tester.getSize(find.byTooltip('选择规划日期')).width, greaterThan(100));
    await tap(tester, find.byTooltip('选择规划日期'));
    final picker = find.byType(CupertinoDatePicker);
    expect(
      tester.widget<CupertinoDatePicker>(picker).initialDateTime,
      DateTime(2032, 1, 1),
    );
    await tester.drag(find.byType(CupertinoPicker).last, const Offset(0, -70));
    await tester.pumpAndSettle();
    await tap(tester, find.text('取消'));
    expect(find.text('2032年1月1日'), findsOneWidget);
    await tap(tester, find.byTooltip('选择规划日期'));
    await tester.drag(find.byType(CupertinoPicker).last, const Offset(0, -70));
    await tester.pumpAndSettle();
    await tap(tester, find.text('确定'));
    expect(find.text('2032年1月1日'), findsNothing);
    expect(find.textContaining(RegExp(r'^2032年1月\d+日$')), findsOneWidget);
    await tap(tester, find.byTooltip('回到现在'));
    expect(timeline(tester).now, 1260);
    await tap(tester, find.byTooltip('前一天'));
    expect(find.text('12月30日'), findsOneWidget);
    expect(find.text('仅查看'), findsOneWidget);
    expect(find.byTooltip('新建时间段'), findsNothing);
    expect(find.byTooltip('时间模板'), findsNothing);
    await tap(tester, find.text('以往安排'));
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).onChanged,
      isNull,
    );
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('前一天'));
    expect(timeline(tester).blocks, isEmpty);
    expect(await repo.loadSavedDay('2031-12-29'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('点空档建时段，选多项，勾选和撤销同步，切回待办仍可完成', (tester) async {
    await open(tester);
    await scrollMorning(tester);
    await tester.tapAt(morningPoint(tester));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '学习');
    await tap(tester, find.text('整理笔记'));
    await tap(tester, find.text('听课'));
    await tap(tester, find.text('保存'));
    final saved = (await repo.loadDay(today)).single;
    expect(saved.start, 540);
    expect(saved.keys, unorderedEquals(['t:$a', 't:$b']));
    expect(find.byTooltip('未安排（0 项）'), findsNothing);
    expect(find.byIcon(Icons.inbox_outlined), findsNothing);
    await tap(tester, find.text('0/2'));
    await tap(tester, find.text('听课'));
    expect((await tasks.getTaskById(b))!.completed, isTrue);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    await tap(tester, find.byTooltip('待办'));
    expect(find.text('听课'), findsNothing);
    await tap(tester, find.byType(Checkbox));
    await tap(tester, find.byTooltip('规划'));
    await scrollMorning(tester);
    await tap(tester, find.text('2/2'));
    await tap(tester, find.text('听课'));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('待办'));
    expect(find.text('听课'), findsOneWidget);
    expect(find.text('整理笔记'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('长按未安排拖入空白和已有时间段，移动并上下拉伸，重叠回退', (tester) async {
    await repo.saveDay(today, [const PlanBlock(720, 780, name: '午餐')]);
    await open(tester);
    await tap(tester, find.byTooltip('未安排（2 项）'));
    await scrollMorning(tester);
    final offset = morningPoint(tester);
    await longDrag(tester, find.text('整理笔记'), offset);
    expect((await repo.loadDay(today)).first.keys, ['t:$a']);
    await longDrag(tester, find.text('听课'), offset);
    expect((await repo.loadDay(today)).first.keys, ['t:$a', 't:$b']);
    expect(find.byIcon(Icons.inbox_outlined), findsNothing);
    expect(find.byKey(const ValueKey('plan-inbox')), findsNothing);
    expect(find.byKey(const ValueKey('plan-start-540')), findsNothing);
    final first = find.byKey(const ValueKey('plan-block-540'));
    await longDrag(
      tester,
      first,
      tester.getCenter(first) + const Offset(0, 60),
    );
    expect((await repo.loadDay(today)).first.start, 570);
    expect(find.byTooltip('回到现在').hitTestable(), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('plan-end-570')),
      const Offset(0, 60),
    );
    await tester.pumpAndSettle();
    expect((await repo.loadDay(today)).first.end, 660);
    await tester.drag(
      find.byKey(const ValueKey('plan-start-570')),
      const Offset(0, -30),
    );
    await tester.pumpAndSettle();
    expect((await repo.loadDay(today)).first.start, 555);
    final moved = find.byKey(const ValueKey('plan-block-555'));
    await longDrag(
      tester,
      moved,
      tester.getCenter(moved) + const Offset(0, 150),
    );
    expect(find.textContaining('重叠'), findsOneWidget);
    expect((await repo.loadDay(today)).first.start, 555);
    expect(find.byTooltip('回到现在').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> browse(WidgetTester tester, double distance) async {
    final finger = await tester.startGesture(const Offset(210, 400));
    await finger.moveBy(Offset(0, distance.sign * 20));
    await tester.pump();
    await finger.moveBy(Offset(0, distance));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
  }

  testWidgets('规划手动滚动分两段收起，反向先恢复工具行，跳转和切换保留位置', (tester) async {
    await open(tester);
    final dateAction = find.byTooltip('回到现在');
    final button = find.byTooltip('时间模板');
    expect(dateAction.hitTestable(), findsOneWidget);
    final initial = tester.getCenter(button).dy;
    await scrollMorning(tester);
    expect(tester.getCenter(button).dy, initial);
    await browse(tester, -50);
    expect(dateAction.hitTestable(), findsNothing);
    expect(button.hitTestable(), findsOneWidget);
    expect(tester.getCenter(button).dy, closeTo(initial - 48, 0.5));
    await browse(tester, -180);
    expect(button.hitTestable(), findsNothing);
    await browse(tester, 44);
    expect(button.hitTestable(), findsOneWidget);
    expect(dateAction.hitTestable(), findsNothing);
    final timeline = tester.widget<PlanTimeline>(find.byType(PlanTimeline));
    final offset = timeline.controller.offset;
    await tap(tester, find.byTooltip('待办'));
    expect(find.byTooltip('搜索与筛选').hitTestable(), findsOneWidget);
    expect(find.text('0/2'), findsOneWidget);
    await tap(tester, find.byTooltip('规划'));
    expect(
      tester.widget<PlanTimeline>(find.byType(PlanTimeline)).controller.offset,
      offset,
    );
    expect(dateAction.hitTestable(), findsNothing);
    await browse(tester, 58);
    expect(dateAction.hitTestable(), findsOneWidget);
    expect(timeline.controller.offset, greaterThan(0));
    await tap(tester, dateAction);
    expect(dateAction.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('顶部收纳盒横滑不收起，长按选中才显示调整手柄，浏览时间轴后隐藏', (tester) async {
    for (var i = 0; i < 6; i++) {
      await tasks.createTask(title: '收纳事项$i');
    }
    await repo.saveDay(today, [const PlanBlock(540, 600, name: '上课')]);
    await open(tester);
    await scrollMorning(tester);
    final inbox = find.byTooltip('未安排（8 项）');
    await tap(tester, inbox);
    final tray = find.byKey(const ValueKey('plan-inbox'));
    expect(tester.getBottomLeft(tray).dy, lessThan(160));
    await tester.drag(tray, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.byTooltip('回到现在').hitTestable(), findsOneWidget);
    await tap(tester, inbox);
    final handle = find.byKey(const ValueKey('plan-start-540'));
    expect(handle, findsNothing);
    await tester.longPress(find.text('上课'));
    await tester.pumpAndSettle();
    expect(handle.hitTestable(), findsOneWidget);
    await browse(tester, -50);
    expect(handle, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('待办只用一行环形进度，点击进度进入历史，两页分别保留收起程度', (tester) async {
    for (var i = 0; i < 24; i++) {
      await tasks.createTask(title: '事项$i');
    }
    await tasks.setCompleted(a, true);
    await open(tester);
    await tap(tester, find.byTooltip('待办'));
    expect(find.text('待办'), findsNothing);
    expect(find.text('规划'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      closeTo(1 / 26, .001),
    );
    final progress = find.text('1/26');
    await tap(tester, progress);
    expect(find.byType(CompletedScreen), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    final top = find.byTooltip('搜索与筛选');
    final y = tester.getCenter(progress).dy;
    await browse(tester, -54);
    expect(top.hitTestable(), findsNothing);
    expect(tester.getCenter(progress).dy, closeTo(y - 48, .5));
    await browse(tester, -170);
    expect(progress.hitTestable(), findsNothing);
    expect(find.byTooltip('新建待办').hitTestable(), findsOneWidget);
    await browse(tester, 45);
    expect(progress.hitTestable(), findsOneWidget);
    expect(top.hitTestable(), findsNothing);
    final before = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position
        .pixels;
    await tap(tester, find.byTooltip('规划'));
    expect(find.byTooltip('回到现在').hitTestable(), findsOneWidget);
    await tap(tester, find.byTooltip('待办'));
    expect(
      tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels,
      before,
    );
    expect(top.hitTestable(), findsNothing);
    await browse(tester, 55);
    expect(top.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('待办全部完成后列表缩短，已收起的顶部恢复，仍可切到规划', (tester) async {
    for (var i = 0; i < 20; i++) {
      await tasks.createTask(title: '条目$i');
    }
    await open(tester);
    await tap(tester, find.byTooltip('待办'));
    await browse(tester, -240);
    final switchToPlan = find.byTooltip('规划');
    expect(switchToPlan.hitTestable(), findsNothing);
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(TodayScreen)),
    );
    for (final task in await tasks.getTasksForToday(today)) {
      await tasks.setCompleted(task.id, true);
    }
    scope.invalidate(todaySummaryProvider(today));
    await tester.pumpAndSettle();
    expect(find.text('22/22').hitTestable(), findsOneWidget);
    expect(find.byTooltip('搜索与筛选').hitTestable(), findsOneWidget);
    await tap(tester, switchToPlan);
    expect(find.byType(PlanTimeline), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('今天存为每周模板，替换需确认，清空后不自动回填且待办保留', (tester) async {
    await repo.saveDay(today, [
      PlanBlock(540, 600, name: '阅读', keys: ['t:$a']),
    ]);
    await open(tester);
    await tap(tester, find.byTooltip('时间模板'));
    final label = DateUtilsHelper.formatMonthDay(today);
    await tap(tester, find.text('将$label存为模板'));
    await tester.enterText(find.byType(TextField), '上课日');
    const days = ['一', '二', '三', '四', '五', '六', '日'];
    await tap(tester, find.text(days[DateTime.parse(today).weekday - 1]));
    await tap(tester, find.text('保存'));
    final template = (await repo.templates()).single;
    expect(template.blocks.single.keys, isEmpty);
    expect(template.days, {DateTime.parse(today).weekday});
    await tap(tester, find.text('套用'));
    await tap(tester, find.text('取消'));
    expect((await repo.loadDay(today)).single.keys, ['t:$a']);
    await tap(tester, find.text('套用'));
    await tap(tester, find.text('替换'));
    expect((await repo.loadDay(today)).single.keys, isEmpty);
    expect(find.byTooltip('未安排（2 项）'), findsOneWidget);
    await tap(tester, find.byTooltip('时间模板'));
    await tap(tester, find.text('清空$label的规划'));
    await tap(tester, find.text('清空'));
    await tap(tester, find.byTooltip('待办'));
    expect(find.text('整理笔记'), findsOneWidget);
    await tap(tester, find.byTooltip('规划'));
    expect(find.text('阅读'), findsNothing);
    expect(await repo.loadDay(today), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('自动套用后不写回模板，长时段直接打卡，移除安排保留完成记录', (tester) async {
    final goal = await GoalRepository(db).createGoal(name: '练习');
    final habits = HabitRepository(db);
    await habits.createHabit(goalId: goal, title: '背单词');
    await repo.saveTemplate(
      PlanTemplate(
        '自习日',
        const [PlanBlock(540, 630, name: '学习')],
        {DateTime.parse(today).weekday},
      ),
    );
    await open(tester);
    await scrollMorning(tester);
    await tap(tester, find.text('学习'));
    await tap(tester, find.text('背单词'));
    await tap(tester, find.text('整理笔记'));
    await tap(tester, find.text('保存'));
    expect((await repo.templates()).single.blocks.single.keys, isEmpty);
    expect(find.byType(Checkbox), findsNWidgets(2));
    await tap(tester, find.byType(Checkbox).first);
    expect(await habits.countCompletionsOn(today), 1);
    await tap(tester, find.text('学习'));
    await tester.ensureVisible(find.text('删除时间段'));
    await tap(tester, find.text('删除时间段'));
    await tap(tester, find.text('删除'));
    expect(await repo.loadDay(today), isEmpty);
    expect(await habits.countCompletionsOn(today), 1);
    expect(await tasks.getTasksForToday(today), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('星期冲突需确认，手动替换当天不改每周默认', (tester) async {
    final weekday = DateTime.parse(today).weekday;
    await repo.saveTemplate(
      PlanTemplate('原模板', const [PlanBlock(540, 600, name: '上课')], {weekday}),
    );
    await repo.saveTemplate(
      const PlanTemplate('新模板', [PlanBlock(600, 660, name: '运动')], {}),
    );
    await open(tester);
    await tap(tester, find.byTooltip('时间模板'));
    await tap(tester, find.text('新模板'));
    await tap(
      tester,
      find.text(['一', '二', '三', '四', '五', '六', '日'][weekday - 1]),
    );
    await tap(tester, find.text('保存'));
    expect(find.text('更改每周设置？'), findsOneWidget);
    await tap(tester, find.text('取消'));
    expect(
      (await repo.templates())
          .singleWhere((t) => t.days.contains(weekday))
          .name,
      '原模板',
    );
    await tap(tester, find.text('保存'));
    await tap(tester, find.text('更改'));
    expect((await repo.loadDay(today)).single.name, '上课');
    final tile = find.ancestor(
      of: find.text('原模板'),
      matching: find.byType(ListTile),
    );
    await tap(tester, find.descendant(of: tile, matching: find.text('套用')));
    await tap(tester, find.text('替换'));
    expect((await repo.loadDay(today)).single.name, '上课');
    expect(
      (await repo.templates())
          .singleWhere((t) => t.days.contains(weekday))
          .name,
      '新模板',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('窄屏大字号，短时间段单项勾选，重复安排仅完成一次', (tester) async {
    await repo.saveDay(today, [
      PlanBlock(540, 555, name: '一段很长很长的标题用来验证布局', keys: ['t:$a']),
      PlanBlock(555, 600, keys: ['t:$a']),
    ]);
    await open(tester, width: 320, scale: 1.5);
    await scrollMorning(tester);
    expect(tester.takeException(), isNull);
    await tap(tester, find.byType(Checkbox).first);
    expect(await tasks.countTodayTasksCompletedOn(today), 1);
    expect(
      tester.widgetList<Checkbox>(find.byType(Checkbox)).every((c) => c.value!),
      isTrue,
    );
    await tap(tester, find.byTooltip('新建时间段'));
    expect(tester.takeException(), isNull);
    await tap(tester, find.text('取消'));
    await tap(tester, find.byTooltip('时间模板'));
    await tap(tester, find.text('新建模板'));
    await tap(tester, find.text('添加时间段'));
    await tap(tester, find.text('保存').last);
    expect(find.text('08:00–09:00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
