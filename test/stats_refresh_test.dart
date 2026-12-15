import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/models/achievement.dart';
import 'package:memo_app/models/stats.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/stats/stats_screen.dart';

const _december = StatsMonthKey(year: 2026, month: 12);
const _november = StatsMonthKey(year: 2026, month: 11);

AppStats _stats(int tasks) => AppStats(
  totalGoals: 0,
  completedGoals: 0,
  inProgressGoals: 0,
  totalTasks: tasks,
  completedTasks: tasks,
  difficultyDistribution: {},
  monthlyCompletions: {},
  monthlyTaskCount: tasks,
);

TaskInsightsData _review(int created) => (
  created: created,
  completed: 0,
  withDeadline: 0,
  onTime: 0,
  averageMinutes: null,
  open: 0,
  overdue: 0,
  oldest: null,
);

StreakInfo _streak(int days) =>
    StreakInfo(currentStreak: days, longestStreak: days, badges: []);

Future<void> _showStats(
  WidgetTester tester, {
  required FutureOr<AppStats> Function(StatsMonthKey) month,
  FutureOr<TaskInsightsData> Function(int)? review,
  FutureOr<StreakInfo> Function()? streak,
}) async {
  // 整页能放下一屏时，也应能从顶部下拉。
  await tester.binding.setSurfaceSize(const Size(430, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        statsMonthProvider.overrideWith((_) => _december),
        appStatsProvider.overrideWith((_, key) => month(key)),
        taskInsightsProvider.overrideWith(
          (_, days) => review == null ? _review(days) : review(days),
        ),
        streakInfoProvider.overrideWith(
          (_) => streak == null ? _streak(1) : streak(),
        ),
      ],
      child: const MaterialApp(home: StatsScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pull(WidgetTester tester) async {
  await tester.dragFrom(const Offset(80, 100), const Offset(0, 960));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('统计下拉刷新当前月份、复盘和成就，等待最后一项完成并保留选择', (tester) async {
    final months = <StatsMonthKey>[];
    final ranges = <int>[];
    var streakLoads = 0;
    final pending = Completer<TaskInsightsData>();
    await _showStats(
      tester,
      month: (key) {
        months.add(key);
        return _stats(months.length);
      },
      review: (days) {
        ranges.add(days);
        return ranges.length == 3 ? pending.future : _review(days);
      },
      streak: () => _streak(++streakLoads),
    );
    expect(find.byIcon(CupertinoIcons.arrow_clockwise), findsNothing);
    await tester.tap(find.byTooltip('上个月'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('近 30 天'));
    await tester.pumpAndSettle();
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.text('+30'), findsOneWidget);

    await _pull(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(months, [_december, _november, _november]);
    expect(ranges, [7, 30, 30]);
    expect(streakLoads, 2);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    expect(find.text('+30'), findsOneWidget);
    pending.complete(_review(35));
    await tester.pumpAndSettle();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.textContaining('待办 3 项 · 习惯打卡'), findsOneWidget);
    expect(find.text('+35'), findsOneWidget);
    expect(find.text('2 天'), findsNWidgets(2));
  });

  testWidgets('统计刷新失败保留旧数据，再次下拉可恢复', (tester) async {
    var loads = 0;
    await _showStats(
      tester,
      month: (_) async {
        if (++loads == 2) throw StateError('读取失败');
        return _stats(loads);
      },
    );
    await _pull(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('刷新统计失败'), findsOneWidget);
    expect(find.textContaining('待办 1 项 · 习惯打卡'), findsOneWidget);
    await _pull(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('待办 3 项 · 习惯打卡'), findsOneWidget);
  });

  testWidgets('切月加载中保留原月份，失败可重试且不把旧数字标在新月份下', (tester) async {
    final november = Completer<AppStats>();
    var attempts = 0;
    await _showStats(
      tester,
      month: (key) {
        if (key == _december) return _stats(12);
        return ++attempts == 1 ? november.future : _stats(11);
      },
    );
    await tester.tap(find.text('近 30 天'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('上个月'));
    await tester.pumpAndSettle();
    expect(find.text('2026年12月'), findsOneWidget);
    expect(find.textContaining('待办 12 项 · 习惯打卡'), findsOneWidget);
    november.completeError(StateError('月份加载失败'));
    await tester.pumpAndSettle();
    expect(find.text('2026年11月'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.textContaining('待办 11 项 · 习惯打卡'), findsOneWidget);
    expect(find.text('+30'), findsOneWidget);
  });
}
