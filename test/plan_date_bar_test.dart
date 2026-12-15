import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/screens/today/plan_date_bar.dart';
import 'package:memo_app/widgets/memo_app_bar.dart';

void main() {
  testWidgets('规划页日期居中，未来待办数量和屏宽不改变两侧入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final selected = <String>[];

    for (final width in [320.0, 390.0, 820.0]) {
      tester.view.physicalSize = Size(width, 760);
      for (final hasFuture in [false, true]) {
        final items = {
          '搜索与筛选': CupertinoIcons.search,
          '已完成': CupertinoIcons.checkmark_circle,
          if (hasFuture) '未来待办（12 项）': CupertinoIcons.calendar,
        };
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: SizedBox(
                height: MemoAppBar.toolbarHeight,
                child: PlanDateBar(
                  today: '2031-12-30',
                  date: '2032-12-31',
                  onDateChanged: (_) {},
                  onNow: () {},
                  actions: [
                    for (final item in items.entries)
                      (item.value, item.key, () => selected.add(item.key)),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final more = find.byTooltip('更多操作');
        expect(more.hitTestable(), findsOneWidget);
        final left = tester.getCenter(find.byTooltip('回到现在')).dx;
        expect(tester.getCenter(more).dx, closeTo(width - left, .5));
        expect(
          tester.getCenter(find.text('2032年12月31日')).dx,
          closeTo(width / 2, .5),
        );
        for (final entry in items.entries) {
          expect(find.byIcon(entry.value), findsNothing);
        }

        if (width != 390) continue;
        for (final label in items.keys) {
          await tester.tap(more);
          await tester.pumpAndSettle();
          expect(
            find.text('未来待办（12 项）'),
            hasFuture ? findsOneWidget : findsNothing,
          );
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(selected, [label]);
          selected.clear();
        }
      }
    }
  });
}
