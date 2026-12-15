import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/main.dart';
import 'package:memo_app/models/day_plan.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/repositories/plan_repository.dart';
import 'package:memo_app/screens/focus/focus_screen.dart';
import 'package:memo_app/screens/goals/goals_screen.dart';
import 'package:memo_app/screens/stats/stats_screen.dart';
import 'package:memo_app/screens/today/plan_timeline.dart';
import 'package:memo_app/screens/today/today_screen.dart';
import 'package:memo_app/services/focus_session.dart';
import 'package:memo_app/services/focus_store.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:memo_app/widgets/floating_tab_bar.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _bar = find.byType(FloatingTabBar);
Finder _tab(String label) =>
    find.descendant(of: _bar, matching: find.byTooltip(label));

double _indicatorX(WidgetTester tester) {
  final indicator = find.descendant(
    of: _bar,
    matching: find.byWidgetPredicate(
      (w) => w is ClipRRect && w.clipper != null,
    ),
  );
  final clip = tester.widget<ClipRRect>(indicator).clipper!;
  return tester.getTopLeft(indicator).dx +
      clip.getClip(tester.getSize(indicator)).center.dx;
}

void main() {
  late DatabaseHelper database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Memo',
      packageName: 'com.memo.memo_app',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    database = DatabaseHelper.forTesting(inMemoryDatabasePath);
    await database.database;
  });
  tearDown(() => database.close());

  Future<void> openApp(
    WidgetTester tester, {
    Size size = const Size(390, 800),
    double bottom = 0,
    int? itemCount,
  }) async {
    final items = [
      for (var i = 0; i < (itemCount ?? 0); i++)
        TodayItem(id: '$i', title: '事项$i', isHabit: false, completed: false),
    ];
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..viewPadding = FakeViewPadding(bottom: bottom)
      ..padding = FakeViewPadding(bottom: bottom);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          if (itemCount != null)
            todaySummaryProvider.overrideWith(
              (_, _) async =>
                  TodaySummary(items: items, completed: 0, total: items.length),
            ),
        ],
        child: MemoApp(
          initialization: Future<void>.value(),
          startBackgroundServices: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('今日和专注从启动常驻，点击和切换宽屏都保留页面', (WidgetTester tester) async {
    await openApp(tester);
    final today = tester.state(find.byType(TodayScreen));
    final focus = tester.state(find.byType(FocusScreen, skipOffstage: false));
    expect(TickerMode.valuesOf(focus.context).enabled, isFalse);
    expect(find.byType(GoalsScreen, skipOffstage: false), findsNothing);
    expect(
      find.descendant(of: _bar, matching: find.byType(Text)),
      findsNothing,
    );
    await tester.tap(_tab('专注'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始专注'), findsOneWidget);
    expect(TickerMode.valuesOf(focus.context).enabled, isTrue);
    expect(TickerMode.valuesOf(today.context).enabled, isFalse);

    tester.view.physicalSize = const Size(1024, 680);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    expect(tester.state(find.byType(FocusScreen)), same(focus));
    final rail = find.byType(NavigationRail);
    expect(
      tester.widget<NavigationRail>(rail).labelType,
      NavigationRailLabelType.none,
    );
    await tester.tap(
      find.descendant(of: rail, matching: find.byIcon(memoTabs.first.$2)),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('新建待办'), findsOneWidget);
    tester.view.physicalSize = const Size(390, 800);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(TodayScreen)), same(today));
    expect(_bar, findsOneWidget);
  });

  testWidgets('Windows F5 只刷新当前标签，规划和专注不触发列表刷新', (tester) async {
    await openApp(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TodayScreen)),
      listen: false,
    );
    final today = todaySummaryProvider(DateUtilsHelper.todayString());
    final summary = container.read(today);
    await tester.tap(_tab('目标'));
    await tester.pumpAndSettle();
    expect(find.text('暂无长期目标'), findsOneWidget);
    await GoalRepository(database).createGoal(name: '每日阅读');
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(find.text('每日阅读'), findsOneWidget);
    expect(container.read(today), same(summary));
    final goals = container.read(goalsWithProgressProvider);
    await tester.tap(_tab('今日'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('规划'));
    await tester.pumpAndSettle();
    expect(find.byType(PlanTimeline), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    await tester.tap(_tab('专注'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(container.read(today), same(summary));
    expect(container.read(goalsWithProgressProvider), same(goals));
    expect(find.byTooltip('开始专注'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('停在今日页时，后台专注页也结算上次已到期的专注', (tester) async {
    final store = FocusStore(database);
    final start = DateTime.now().subtract(const Duration(minutes: 25));
    await store.save(
      await store.load(start),
      FocusSession.initial.start(start),
      start,
    );
    expect(await store.days(), isEmpty);
    await openApp(tester);
    expect(find.byType(TodayScreen), findsOneWidget);
    expect((await store.days()).single['rounds'], 1);
    await tester.tap(_tab('专注'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始休息'), findsOneWidget);
    expect((await store.days()).single['rounds'], 1);
  });

  testWidgets('窄屏安全区、语义、两个新增按钮和提示条互不遮挡', (tester) async {
    await openApp(tester, size: const Size(320, 640), bottom: 34);
    final glass = find.descendant(
      of: _bar,
      matching: find.byType(BackdropFilter),
    );
    expect(tester.getBottomLeft(glass).dy, lessThanOrEqualTo(640 - 34));
    double previousX = 0;
    for (final label in ['今日', '专注', '目标', '统计', '设置']) {
      final tab = _tab(label);
      final rect = tester.getRect(tab);
      expect(rect.width, greaterThanOrEqualTo(48));
      expect(rect.height, greaterThanOrEqualTo(48));
      expect(rect.center.dx, greaterThan(previousX));
      previousX = rect.center.dx;
      expect(
        tester.getSemantics(tab),
        isSemantics(
          label: label,
          role: SemanticsRole.tab,
          isSelected: label == '今日',
          isButton: true,
          hasTapAction: true,
        ),
      );
    }
    final fab = find.byType(FloatingActionButton);
    expect(tester.widget<FloatingActionButton>(fab).shape, isA<CircleBorder>());
    expect(tester.getSize(fab), const Size.square(56));
    expect(
      find.ancestor(of: fab, matching: find.byType(ClipOval)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: fab, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    expect(tester.getBottomLeft(fab).dy, lessThan(tester.getTopLeft(glass).dy));
    ScaffoldMessenger.of(
      tester.element(fab),
    ).showSnackBar(const SnackBar(content: Text('已移除待办')));
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('已移除待办')).dy,
      lessThan(tester.getTopLeft(fab).dy),
    );
    expect(fab.hitTestable(), findsOneWidget);
    await tester.tap(_tab('目标'));
    await tester.pumpAndSettle();
    expect(find.text('长期目标'), findsOneWidget);
    expect(tester.getBottomLeft(fab).dy, lessThan(tester.getTopLeft(glass).dy));
    expect(fab.hitTestable(), findsOneWidget);
  });

  testWidgets('小屏规划铺到悬浮栏下方，最后一个时段可滚到导航上方，仍能切页', (tester) async {
    await PlanRepository(database).saveDay(DateUtilsHelper.todayString(), [
      const PlanBlock(1380, 1440, name: '睡前阅读'),
    ]);
    await openApp(tester, size: const Size(320, 640), bottom: 34);
    final glass = find.descendant(
      of: _bar,
      matching: find.byType(BackdropFilter),
    );
    final navRect = tester.getRect(glass);
    await tester.tap(find.byTooltip('规划'));
    await tester.pumpAndSettle();
    final timeline = find.byType(PlanTimeline);
    expect(tester.getBottomLeft(timeline).dy, 640);
    expect(tester.getRect(glass), navRect);
    await tester.dragFrom(const Offset(156, 300), const Offset(0, -3600));
    await tester.pumpAndSettle();
    final last = find.byKey(const ValueKey('plan-block-1380'));
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(last).dy, lessThan(navRect.top));
    expect(tester.getRect(glass), navRect);
    await tester.tap(_tab('专注'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始专注').hitTestable(), findsOneWidget);
    await tester.tap(_tab('今日'));
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
  });

  testWidgets('小屏专注表盘保留三位分钟，横屏键盘下可修改设置', (tester) async {
    await openApp(tester, size: const Size(320, 568), bottom: 24);
    await tester.tap(_tab('专注'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始专注').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('专注设置'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(568, 320);
    tester.view.viewInsets = const FakeViewPadding(bottom: 185);
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField).first;
    await tester.ensureVisible(field);
    await tester.enterText(field, '240');
    await tester.pumpAndSettle();
    expect(find.text('保存').hitTestable(), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    expect(find.text('240:00'), findsOneWidget);
    expect(find.byTooltip('开始专注').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('按住横拖只移动指示器，取消复位，松手直达目标页', (tester) async {
    await openApp(tester);
    final start = tester.getCenter(_tab('今日'));
    final target = tester.getCenter(_tab('设置'));
    final drag = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 650));
    await drag.moveTo(target);
    await tester.pump();
    expect(_indicatorX(tester), closeTo(target.dx, 0.1));
    expect(find.byType(TodayScreen), findsOneWidget);
    expect(find.byType(StatsScreen, skipOffstage: false), findsNothing);
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(_indicatorX(tester), closeTo(start.dx, 0.1));
    await tester.dragFrom(start, target - start + const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(find.text('待办提醒'), findsOneWidget);
    expect(find.byType(StatsScreen, skipOffstage: false), findsNothing);
    expect(_indicatorX(tester), closeTo(target.dx, 0.1));
  });

  testWidgets('导航手势不抢占今日列表的左滑与长按重排', (tester) async {
    await openApp(tester, itemCount: 3);
    await tester.drag(find.text('事项0'), const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(find.byTooltip('编辑'), findsOneWidget);
    await tester.drag(find.text('事项0'), const Offset(140, 0));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(tester.getCenter(find.text('事项0')));
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(tester.getCenter(find.text('事项2')));
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('事项0')).dy,
      greaterThan(tester.getCenter(find.text('事项1')).dy),
    );
    expect(_indicatorX(tester), closeTo(tester.getCenter(_tab('今日')).dx, 0.1));
  });

  testWidgets('快速改选平滑接续，保留滚动位置和末项留白', (tester) async {
    await openApp(tester, itemCount: 30);
    final list = find.byType(Scrollable);
    await tester.drag(list, const Offset(0, -350));
    await tester.pumpAndSettle();
    final before = tester.state<ScrollableState>(list).position.pixels;
    expect(before, greaterThan(0));
    await tester.tap(_tab('统计'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(StatsScreen), findsOneWidget);
    final intermediate = _indicatorX(tester);
    expect(intermediate, greaterThan(tester.getCenter(_tab('今日')).dx));
    expect(intermediate, lessThan(tester.getCenter(_tab('统计')).dx));
    await tester.tap(_tab('专注'));
    await tester.pump();
    expect(_indicatorX(tester), closeTo(intermediate, 0.1));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始专注'), findsOneWidget);
    expect(_indicatorX(tester), closeTo(tester.getCenter(_tab('专注')).dx, 0.1));
    await tester.tap(_tab('今日'));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(list).position.pixels, before);
    await tester.drag(list, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('事项29')).dy,
      lessThan(tester.getTopLeft(find.byType(FloatingActionButton)).dy),
    );
  });

  testWidgets('两种系统减弱动效设置均在第一帧完成切页和指示器移动', (tester) async {
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    addTearDown(platform.clearPlatformBrightnessTestValue);
    platform.platformBrightnessTestValue = Brightness.dark;
    await openApp(tester);
    for (final (features, label, page) in [
      (const FakeAccessibilityFeatures(reduceMotion: true), '专注', FocusScreen),
      (
        const FakeAccessibilityFeatures(
          disableAnimations: true,
          highContrast: true,
        ),
        '今日',
        TodayScreen,
      ),
    ]) {
      platform.accessibilityFeaturesTestValue = features;
      await tester.pump();
      await tester.tap(_tab(label));
      await tester.pump();
      expect(
        _indicatorX(tester),
        closeTo(tester.getCenter(_tab(label)).dx, 0.1),
      );
      expect(tester.getTopLeft(find.byType(page)), Offset.zero);
      expect(tester.getSemantics(_tab(label)), isSemantics(isSelected: true));
    }
  });

  Future<void> startWith(
    WidgetTester tester,
    Future<void> initialization,
    Future<TodaySummary> summary,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          todaySummaryProvider.overrideWith((_, _) => summary),
        ],
        child: MemoApp(
          initialization: initialization,
          startBackgroundServices: false,
        ),
      ),
    );
  }

  final logo = find.image(const ExactAssetImage('assets/launch_logo.png'));
  const empty = TodaySummary(items: [], completed: 0, total: 0);

  testWidgets('启动等待首屏数据，标志收起后后台恢复不重播', (tester) async {
    final databaseReady = Completer<void>();
    final today = Completer<TodaySummary>();
    await startWith(tester, databaseReady.future, today.future);
    expect(logo, findsOneWidget);
    expect(find.bySemanticsLabel('正在准备 Memo'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.getSize(find.byType(Image)), const Size.square(88));
    expect(tester.getCenter(find.byType(Image)), const Offset(400, 300));
    databaseReady.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(logo, findsOneWidget);
    final todayState = tester.state(find.byType(TodayScreen));
    expect(find.byTooltip('新建待办').hitTestable(), findsNothing);

    today.complete(empty);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final mark = find.byType(Image);
    final width = tester.getTopRight(mark).dx - tester.getTopLeft(mark).dx;
    expect(width, allOf(lessThan(88), greaterThan(70)));
    expect(tester.getTopLeft(find.byType(TodayScreen)).dy, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 220));
    expect(logo, findsNothing);
    expect(mark, findsNothing);
    expect(tester.state(find.byType(TodayScreen)), same(todayState));
    expect(tester.getTopLeft(find.byType(TodayScreen)), Offset.zero);
    expect(find.byTooltip('新建待办').hitTestable(), findsOneWidget);
    await tester.tap(_tab('专注'));
    await tester.pumpAndSettle();
    final focus = tester.state(find.byType(FocusScreen));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(logo, findsNothing);
    expect(tester.state(find.byType(FocusScreen)), same(focus));
    await tester.pumpAndSettle();
  });

  for (final (name, features) in [
    ('减弱动态效果', const FakeAccessibilityFeatures(reduceMotion: true)),
    ('停用动画', const FakeAccessibilityFeatures(disableAnimations: true)),
  ]) {
    testWidgets('深色启动遵循「$name」，清单就绪即显示', (tester) async {
      final platform = tester.platformDispatcher;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      addTearDown(platform.clearAccessibilityFeaturesTestValue);
      platform.platformBrightnessTestValue = Brightness.dark;
      platform.accessibilityFeaturesTestValue = features;
      final today = Completer<TodaySummary>();
      await startWith(tester, Future<void>.value(), today.future);
      await tester.pump();
      expect(logo, findsOneWidget);
      expect(
        Theme.of(tester.element(logo)).scaffoldBackgroundColor,
        const Color(0xFF0D0D10),
      );
      today.complete(empty);
      await tester.pump();
      await tester.pump();
      expect(logo, findsNothing);
      expect(tester.getTopLeft(find.byType(TodayScreen)), Offset.zero);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('首屏读取失败时正常进入首页重试，不停在启动页', (tester) async {
    final today = Completer<TodaySummary>();
    await startWith(tester, Future<void>.value(), today.future);
    await tester.pump();
    today.completeError(Exception('failed to read today'));
    await tester.pumpAndSettle();
    expect(logo, findsNothing);
    expect(find.text('内容加载失败'), findsOneWidget);
    expect(find.text('重试').hitTestable(), findsOneWidget);
  });

  testWidgets('startup failure shows a recoverable error screen', (
    WidgetTester tester,
  ) async {
    final initialization = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        child: MemoApp(
          initialization: initialization.future,
          startBackgroundServices: false,
        ),
      ),
    );
    initialization.completeError(Exception('database unavailable'));
    await tester.pumpAndSettle();

    expect(logo, findsNothing);
    expect(find.text('Memo 暂时无法启动'), findsOneWidget);
    expect(find.text('重新尝试').hitTestable(), findsOneWidget);
  });
}
