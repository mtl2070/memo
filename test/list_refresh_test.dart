import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/trash_repository.dart';
import 'package:memo_app/screens/tasks/future_tasks_screen.dart';
import 'package:memo_app/screens/today/today_screen.dart';
import 'package:memo_app/screens/trash/trash_screen.dart';

void main() {
  final task = Task(
    id: '1',
    title: '归还图书',
    createdAt: 0,
    startDate: '2099-01-01',
  );

  Future<void> pull(WidgetTester tester) async {
    await tester.dragFrom(const Offset(140, 165), const Offset(0, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('未来待办可从空白处下拉，失败保留原列表，再次下拉能恢复', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          futureTasksProvider.overrideWith((_, day) async {
            expect(day, '2026-12-13');
            reads++;
            if (reads == 3) throw StateError('读取失败');
            return [if (reads == 2) task];
          }),
        ],
        child: const MaterialApp(home: FutureTasksScreen(today: '2026-12-13')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('没有未来待办'), findsOneWidget);
    await pull(tester);
    await tester.pumpAndSettle();
    expect(find.text(task.title), findsOneWidget);
    await pull(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('刷新未来待办失败'), findsOneWidget);
    expect(find.text(task.title), findsOneWidget);
    await pull(tester);
    await tester.pumpAndSettle();
    expect(find.text('没有未来待办'), findsOneWidget);
    expect(reads, 4);
  });

  testWidgets('回收站首次加载失败可重试，短列表和空列表都能下拉', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          trashItemsProvider.overrideWith((_) async {
            reads++;
            if (reads == 1) throw StateError('暂时不可用');
            return [
              if (reads == 3)
                TrashItem(id: '1', type: 'task', title: '旧笔记', deletedAt: 0),
            ];
          }),
        ],
        child: const MaterialApp(home: TrashScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('回收站为空'), findsOneWidget);
    await pull(tester);
    await tester.pumpAndSettle();
    expect(find.text('旧笔记'), findsOneWidget);
    await pull(tester);
    await tester.pumpAndSettle();
    expect(find.text('回收站为空'), findsOneWidget);
    expect(reads, 4);
  });

  testWidgets('数据变动后自动重读失败仍显示重试入口，不把旧数据当作最新记录', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          trashItemsProvider.overrideWith((_) async {
            if (++reads == 2) throw StateError('重读失败');
            return [
              if (reads == 1)
                TrashItem(id: '1', type: 'task', title: '旧内容', deletedAt: 0),
            ];
          }),
        ],
        child: const MaterialApp(home: TrashScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('旧内容'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrashScreen)),
      listen: false,
    );
    refreshTaskContainer(container);
    await tester.pumpAndSettle();
    expect(find.text('旧内容'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('回收站为空'), findsOneWidget);
  });

  testWidgets('Windows 下拉与 F5 共用一次刷新，二级页和弹窗不会误刷后台', (tester) async {
    var todayReads = 0;
    var futureReads = 0;
    final pending = Completer<List<Task>>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todaySummaryProvider.overrideWith((_, _) async {
            todayReads++;
            return TodaySummary(items: [], completed: 0, total: 0);
          }),
          futureTasksProvider.overrideWith((_, _) async {
            if (++futureReads == 2) return pending.future;
            return [task];
          }),
        ],
        child: const MaterialApp(home: TodayScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('未来待办（1 项）'));
    await tester.pumpAndSettle();
    await pull(tester);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await pull(tester);
    expect((todayReads, futureReads), (1, 2));
    pending.complete([task]);
    await tester.pumpAndSettle();
    await tester.tap(find.text(task.title));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect((todayReads, futureReads), (1, 2));
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect((todayReads, futureReads), (1, 3));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect((todayReads, futureReads), (2, 4));
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
