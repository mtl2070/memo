import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/today/today_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CheckboxTasks extends Fake implements TaskRepository {
  final completed = <String>[];

  @override
  Future<void> setCompleted(String id, bool completed) async {
    expect(completed, isTrue);
    this.completed.add(id);
  }
}

void main() {
  for (final future in [false, true]) {
    testWidgets(
      '${future ? 'future' : 'today'} task taps show times, swipes reveal actions and checkbox completes',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final tasks = _CheckboxTasks();
        final createdAt = DateTime(2026, 11, 2, 9, 4, 5).millisecondsSinceEpoch;
        final updatedAt = DateTime(2026, 11, 3, 8, 7, 6).millisecondsSinceEpoch;
        final task = Task(
          id: 'task',
          title: '整理笔记',
          createdAt: createdAt,
          updatedAt: future ? null : updatedAt,
          startDate: future ? '2099-01-01' : null,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              taskRepositoryProvider.overrideWithValue(tasks),
              futureTasksProvider.overrideWith(
                (_, __) async => [if (future) task],
              ),
              todaySummaryProvider.overrideWith(
                (_, __) async => TodaySummary(
                  items: [
                    if (!future)
                      TodayItem(
                        id: task.id,
                        title: task.title,
                        isHabit: false,
                        completed: false,
                        createdAt: task.createdAt,
                        updatedAt: task.updatedAt,
                      ),
                  ],
                  completed: 0,
                  total: future ? 0 : 1,
                ),
              ),
            ],
            child: const MaterialApp(home: TodayScreen()),
          ),
        );
        await tester.pumpAndSettle();
        if (future) {
          await tester.tap(find.byTooltip('未来待办（1 项）'));
          await tester.pumpAndSettle();
        }
        final checkbox = find.byType(Checkbox);
        await tester.tapAt(tester.getCenter(checkbox) - const Offset(100, 0));
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        for (final value in [
          task.title,
          '创建时间',
          '2026-11-02 09:04:05',
          '更新时间',
          future ? '暂无记录' : '2026-11-03 08:07:06',
        ]) {
          expect(
            find.descendant(of: dialog, matching: find.text(value)),
            findsOneWidget,
          );
        }
        expect(tasks.completed, isEmpty);
        await tester.tapAt(const Offset(8, 8));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(find.byTooltip('编辑'), findsNothing);

        await tester.drag(find.text(task.title), const Offset(-140, 0));
        await tester.pumpAndSettle();
        expect(find.byTooltip('编辑'), findsOneWidget);
        expect(dialog, findsNothing);
        await tester.drag(find.text(task.title), const Offset(140, 0));
        await tester.pumpAndSettle();
        await tester.tap(checkbox);
        await tester.pumpAndSettle();
        expect(tasks.completed, [task.id]);
        expect(dialog, findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'holding a today row reorders it without opening its actions or refreshing',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final items = [
        for (final id in ['a', 'b', 'c'])
          TodayItem(id: id, title: id, isHabit: false, completed: false),
      ];
      var loads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            todaySummaryProvider.overrideWith((_, __) async {
              loads++;
              return TodaySummary(
                items: items,
                completed: 0,
                total: items.length,
              );
            }),
            futureTasksProvider.overrideWith((_, __) async => []),
          ],
          child: const MaterialApp(home: TodayScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final start = tester.getCenter(find.text('a'));
      final end = tester.getCenter(find.text('c'));
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(end);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      final order = prefs.getStringList('today_item_order')!;
      expect(order.indexOf('t:a'), greaterThan(order.indexOf('t:b')));
      expect(find.byTooltip('编辑'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(loads, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final length in [0, 1, 30]) {
    testWidgets(
      'pull refresh waits for today and future on a list of $length',
      (tester) async {
        final summary = TodaySummary(
          items: List.generate(
            length,
            (i) => TodayItem(
              id: 't$i',
              title: '待办$i',
              isHabit: false,
              completed: false,
            ),
          ),
          completed: 0,
          total: length,
        );
        final summaryReload = Completer<TodaySummary>();
        final upcomingReload = Completer<List<Task>>();
        var loads = 0;
        var futureLoads = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              todaySummaryProvider.overrideWith((_, __) async {
                if (loads++ == 0) return summary;
                return summaryReload.future;
              }),
              futureTasksProvider.overrideWith((_, __) async {
                if (futureLoads++ == 0) return [];
                return upcomingReload.future;
              }),
            ],
            child: const MaterialApp(home: TodayScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.refresh), findsNothing);
        expect(find.byIcon(Icons.event_note_outlined), findsNothing);
        await tester.dragFrom(const Offset(175, 96), const Offset(0, 420));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(loads, 2);
        expect(futureLoads, 2);
        summaryReload.complete(summary);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(RefreshProgressIndicator), findsOneWidget);
        upcomingReload.complete([
          Task(
            id: 'future',
            title: '准备资料',
            startDate: '2099-01-02',
            dueDate: '2100-01-03',
            createdAt: 0,
          ),
        ]);
        await tester.pumpAndSettle();
        expect(find.byType(RefreshProgressIndicator), findsNothing);
        await tester.tap(find.byTooltip('未来待办（1 项）'));
        await tester.pumpAndSettle();
        expect(find.text('准备资料'), findsOneWidget);
        expect(find.text('2099年1月2日 – 2100年1月3日'), findsOneWidget);
        expect(find.text('未来待办'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('准备资料'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('today shows due and overdue colors in ${brightness.name}', (
      tester,
    ) async {
      final theme = brightness == Brightness.light
          ? AppTheme.light()
          : AppTheme.dark();
      final year = DateTime.now().year;
      final items = [
        TodayItem(
          id: 'r',
          title: '逾期事项',
          isHabit: false,
          completed: false,
          isOverdue: true,
          dueDate: '${year - 1}-12-31',
        ),
        TodayItem(
          id: 'y',
          title: '截止事项',
          isHabit: false,
          completed: false,
          isDueToday: true,
          dueDate: '$year-11-22',
          tags: const ['资料'],
        ),
        TodayItem(
          id: 's',
          title: '开始事项',
          isHabit: false,
          completed: false,
          startsToday: true,
        ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            futureTasksProvider.overrideWith((_, __) async => []),
            todaySummaryProvider.overrideWith(
              (ref, day) async =>
                  TodaySummary(items: items, completed: 0, total: items.length),
            ),
          ],
          child: MaterialApp(theme: theme, home: const TodayScreen()),
        ),
      );
      await tester.pumpAndSettle();
      Card card(String title) => tester.widget<Card>(
        find.ancestor(of: find.text(title), matching: find.byType(Card)),
      );
      final red = card('逾期事项').color!;
      final yellow = card('截止事项').color!;
      expect(red, isNot(yellow));
      expect(card('开始事项').color, isNull);
      expect(
        tester.widget<Text>(find.text('逾期事项')).style?.color,
        theme.colorScheme.error,
      );
      expect(find.text('已逾期'), findsNothing);
      expect(find.text('今日截止'), findsNothing);
      expect(find.text('${year - 1}年12月31日'), findsOneWidget);
      final date = tester.widget<Text>(find.text('11月22日 · 资料'));
      expect(date.style?.fontSize, 12);
      expect(find.byType(Checkbox), findsNWidgets(3));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
