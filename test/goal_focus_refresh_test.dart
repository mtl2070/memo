import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/screens/focus/focus_history_screen.dart';
import 'package:memo_app/screens/goals/goal_detail_screen.dart';
import 'package:memo_app/screens/goals/goals_screen.dart';
import 'package:memo_app/services/focus_store.dart';
import 'package:memo_app/utils/date_utils.dart';

typedef _Row = Map<String, Object?>;

class _HistoryStore extends Fake implements FocusStore {
  final today = DateUtilsHelper.todayString();
  final loadedDays = <String>[];
  final reload = Completer<List<_Row>>();
  int loads = 0;

  @override
  Future<List<_Row>> days() async {
    if (++loads == 1) return [];
    return [
      {'day': today, 'rounds': 1, 'minutes': loads * 10, 'stops': 0},
      {'day': '2000-01-01', 'rounds': 1, 'minutes': 5, 'stops': 0},
    ];
  }

  @override
  Future<List<_Row>> records(String day) async {
    loadedDays.add(day);
    if (loadedDays.length == 1) return [record('阅读')];
    return reload.future;
  }

  _Row record(String title) => {
    'ended_at': DateTime.now().millisecondsSinceEpoch,
    'subject_title': title,
    'minutes': loads * 10,
    'interrupted': 0,
  };
}

Future<void> _pull(WidgetTester tester) async {
  await tester.dragFrom(const Offset(175, 110), const Offset(0, 450));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  final goal = Goal(id: 'g', name: '读书', createdAt: 0);

  testWidgets('目标首次失败可重试，空列表下拉出现目标，再刷新失败保留原内容', (tester) async {
    var loads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          goalsWithProgressProvider.overrideWith((_) async {
            loads++;
            if (loads == 2) return [];
            if (loads != 3) throw StateError('读取失败');
            return [
              GoalWithProgress(
                goal: goal,
                progress: 50,
                phaseCount: 2,
                completedPhaseCount: 1,
                habitCount: 0,
              ),
            ];
          }),
        ],
        child: const MaterialApp(home: GoalsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无长期目标'), findsOneWidget);
    await _pull(tester);
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
    await _pull(tester);
    await tester.pumpAndSettle();
    expect(loads, 4);
    expect(find.text('读书'), findsOneWidget);
    expect(find.textContaining('刷新目标失败'), findsOneWidget);
  });

  testWidgets('目标详情下拉同时更新阶段与关联待办，等待两者完成', (tester) async {
    var details = 0;
    var tasks = 0;
    final reload = Completer<List<Task>>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          goalDetailProvider.overrideWith((_, id) async {
            details++;
            return GoalDetailViewData(
              goal: goal,
              phases: [
                if (details > 1) Phase(id: 'p', goalId: id, name: '第二章'),
              ],
              habits: [],
              progress: 0,
            );
          }),
          goalTasksProvider.overrideWith((_, id) async {
            if (++tasks == 1) return [];
            return reload.future;
          }),
        ],
        child: const MaterialApp(home: GoalDetailScreen(goalId: 'g')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无关联待办'), findsOneWidget);
    await _pull(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(details, 2);
    expect(tasks, 2);
    expect(find.text('第二章'), findsOneWidget);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    reload.complete([Task(id: 't', title: '写笔记', createdAt: 0)]);
    await tester.pumpAndSettle();
    expect(find.text('写笔记'), findsOneWidget);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('专注空记录可下拉，再刷新时保留展开并仅等已加载的明细', (tester) async {
    final store = _HistoryStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [focusStoreProvider.overrideWithValue(store)],
        child: const MaterialApp(home: FocusHistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无专注记录'), findsOneWidget);
    await _pull(tester);
    await tester.pumpAndSettle();
    expect(find.text('20 分钟'), findsOneWidget);
    expect(store.loadedDays, isEmpty);
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
    expect(find.text('阅读'), findsOneWidget);
    await _pull(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.loads, 3);
    expect(store.loadedDays, [store.today, store.today]);
    expect(find.text('30 分钟'), findsOneWidget);
    expect(find.text('阅读'), findsOneWidget);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    store.reload.complete([store.record('写作')]);
    await tester.pumpAndSettle();
    expect(find.text('写作'), findsOneWidget);
    expect(find.text('阅读'), findsNothing);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });
}
