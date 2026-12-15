import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/habit_repository.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/today/completed_screen.dart';
import 'package:memo_app/services/completed_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HabitLog extends HabitRepository {
  _HabitLog() : super(DatabaseHelper.forTesting(':memory:'));
  final dates = {'2026-11-21', '2026-11-20'};
  final entries = <int>[];
  bool fail = false;

  @override
  Future<List<Map<String, dynamic>>> completedRecords({
    int? limit,
    int offset = 0,
  }) async {
    if (fail) throw StateError('读取测试失败');
    return [
      for (final id in entries.skip(offset).take(limit ?? entries.length))
        {
          'id': '$id',
          'title': '打卡$id',
          'completed_date': '2026-11-21',
          'is_habit': 1,
        },
    ];
  }

  @override
  Future<void> setCompletion(
    String habitId,
    String date,
    bool completed,
  ) async {
    expect(habitId, 'habit');
    expect(completed, isFalse);
    dates.remove(date);
  }
}

class _CompletedTasks extends TaskRepository {
  _CompletedTasks() : super(DatabaseHelper.forTesting(':memory:'));
  final ids = {'a', 'b'};

  @override
  Future<void> setCompleted(String id, bool completed) async {
    expect(completed, isFalse);
    ids.remove(id);
  }
}

void main() {
  testWidgets('空列表可下拉，已加载更早记录时刷新失败保留内容，成功后分页不重不漏', (tester) async {
    final habits = _HabitLog();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [habitRepositoryProvider.overrideWithValue(habits)],
        child: const MaterialApp(home: CompletedScreen()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> pull() async {
      await tester.dragFrom(const Offset(160, 130), const Offset(0, 420));
      await tester.pumpAndSettle();
    }

    Future<void> loadMore() async {
      final more = find.text('加载更早记录');
      await tester.scrollUntilVisible(more, 480);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      tester.state<ScrollableState>(find.byType(Scrollable)).position.jumpTo(0);
      await tester.pumpAndSettle();
    }

    expect(find.text('暂无完成记录'), findsOneWidget);
    habits.entries.addAll(
      List.generate(CompletedService.pageSize + 1, (i) => i + 1),
    );
    final oldest = find.text('打卡${habits.entries.last}');
    await pull();
    expect(find.text('打卡1'), findsOneWidget);
    await loadMore();
    expect(oldest, findsOneWidget);
    habits.fail = true;
    await pull();
    expect(find.textContaining('刷新已完成记录失败'), findsOneWidget);
    expect(oldest, findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    habits.fail = false;
    habits.entries.insert(0, 0);
    await pull();
    expect(find.text('打卡0'), findsOneWidget);
    expect(oldest, findsNothing);
    await loadMore();
    for (final id in habits.entries) {
      expect(find.text('打卡$id'), findsOneWidget);
    }
  });

  testWidgets(
    'sliding reveals actions and restores only the chosen historical record',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tasks = _CompletedTasks();
      final habits = _HabitLog();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            habitRepositoryProvider.overrideWithValue(habits),
            taskRepositoryProvider.overrideWithValue(tasks),
            completedHistoryProvider.overrideWith(
              (ref) async => {
                for (final date in habits.dates)
                  date: [
                    CompletedHistoryItem(
                      id: 'habit',
                      title: '阅读',
                      isHabit: true,
                      completedDate: date,
                    ),
                  ],
                '': [
                  for (final id in tasks.ids)
                    CompletedHistoryItem(
                      id: id,
                      title: '阅读',
                      isHabit: false,
                      completedDate: '',
                    ),
                ],
              },
            ),
          ],
          child: const MaterialApp(home: CompletedScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('完成日期未知'), findsOneWidget);
      expect(find.text('待办 · 同名第 1 项'), findsOneWidget);
      expect(find.text('待办 · 同名第 2 项'), findsOneWidget);
      expect(find.byTooltip('撤销本次打卡'), findsNothing);
      final day = find.byKey(const ValueKey('history-true-habit-2026-11-20'));
      await tester.drag(day, const Offset(-230, 0));
      await tester.pumpAndSettle();
      expect(habits.dates, hasLength(2));
      expect(find.byTooltip('移至回收站'), findsNothing);
      await tester.tap(find.byTooltip('撤销本次打卡'));
      await tester.pumpAndSettle();
      expect(habits.dates, {'2026-11-21'});

      final second = find.byKey(const ValueKey('history-false-b-'));
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(find.byTooltip('编辑'), findsOneWidget);
      expect(find.byTooltip('移至回收站'), findsOneWidget);
      await tester.tap(find.byTooltip('恢复为未完成'));
      await tester.pumpAndSettle();
      expect(tasks.ids, {'a'});
      expect(habits.dates, {'2026-11-21'});
      expect(find.textContaining('同名第'), findsNothing);
      expect(find.byKey(const ValueKey('history-false-a-')), findsOneWidget);
      expect(second, findsNothing);
    },
  );
}
