import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:memo_app/core/enums.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/goal_repository.dart';
import 'package:memo_app/screens/goals/goal_detail_screen.dart';
import 'package:memo_app/screens/goals/goal_form_screen.dart';
import 'package:memo_app/screens/goals/goals_screen.dart';
import 'package:memo_app/utils/date_utils.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late DatabaseHelper database;
  late String goalId;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    database = DatabaseHelper.forTesting(inMemoryDatabasePath);
    goalId = await GoalRepository(database).createGoal(name: '读书');
  });
  tearDown(() => database.close());

  Future<void> open(WidgetTester tester, {bool fromList = false}) async {
    final router = GoRouter(
      initialLocation: fromList ? '/goals' : '/goals/$goalId',
      routes: [
        GoRoute(path: '/goals', builder: (_, _) => const GoalsScreen()),
        GoRoute(path: '/goals/new', builder: (_, _) => const GoalFormScreen()),
        GoRoute(
          path: '/goals/:id',
          builder: (_, state) =>
              GoalDetailScreen(goalId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/goals/:id/edit',
          builder: (_, state) =>
              GoalFormScreen(goalId: state.pathParameters['id']!),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(database)],
        child: MaterialApp.router(
          theme: fromList ? AppTheme.dark() : AppTheme.light(),
          routerConfig: router,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('保存编辑后，返回原目标详情立即显示新内容', (tester) async {
    await open(tester);
    expect(find.text('读书'), findsOneWidget);

    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '每月读一本书');
    await tester.enterText(find.byType(TextField).last, '读完后写下笔记');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('目标详情'), findsOneWidget);
    expect(find.text('每月读一本书'), findsOneWidget);
    expect(find.text('读完后写下笔记'), findsOneWidget);
    expect(find.text('读书'), findsNothing);
  });

  testWidgets('小屏深色模式下新建、编辑目标，可确认、取消和清除日期', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, fromList: true);
    expect(find.text('长期目标'), findsOneWidget);
    await tap(tester, find.byTooltip('新建目标'));
    await tester.enterText(find.byType(TextField).first, '每周游泳两次');
    await tap(tester, find.text('困难'));
    await tap(tester, find.text('开始日期'));
    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    await tap(tester, find.text('确定'));
    await tap(tester, find.text('预计完成日期'));
    await tap(tester, find.text('取消'));
    await tap(tester, find.text('保存'));
    final repo = GoalRepository(database);
    final created = (await repo.getAllGoals()).singleWhere(
      (g) => g.name == '每周游泳两次',
    );
    expect(created.difficulty, GoalDifficulty.hard);
    expect(created.startDate, DateUtilsHelper.todayString());
    expect(created.targetDate, isNull);
    await tap(tester, find.text(created.name));
    await tap(tester, find.text('编辑'));
    await tap(tester, find.text('未开始'));
    await tap(tester, find.byTooltip('清除开始日期'));
    await tap(tester, find.text('保存'));
    final edited = (await repo.getGoalById(created.id))!;
    expect(edited.startDate, isNull);
    expect(edited.status, GoalStatus.notStarted);
    expect(find.textContaining('未开始'), findsOneWidget);
  });
}
