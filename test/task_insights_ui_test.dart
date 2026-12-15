import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/widgets/task_insights.dart';

void main() {
  testWidgets('复盘随时段切换统计数据，当前积压不随时段变化', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 660));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          taskInsightsProvider.overrideWith(
            (ref, days) async => (
              created: days == 7 ? 2 : 13,
              completed: days == 7 ? 5 : 8,
              withDeadline: days == 7 ? 0 : 4,
              onTime: days == 7 ? 0 : 3,
              averageMinutes: days == 7 ? 0.5 : 90.0,
              open: 4,
              overdue: 2,
              oldest: (title: '复习', day: '2026-10-10'),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: TaskInsights(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('-3'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('不足 1 分钟'), findsOneWidget);
    expect(find.text('2 项 · 50%'), findsOneWidget);
    await tester.tap(find.text('近 30 天'));
    await tester.pumpAndSettle();
    expect(find.text('13'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    expect(find.text('+5'), findsOneWidget);
    expect(find.text('3/4 · 75%'), findsOneWidget);
    expect(find.text('1.5 小时'), findsOneWidget);
    expect(find.text('2 项 · 50%'), findsOneWidget);
    expect(find.textContaining('复习'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
