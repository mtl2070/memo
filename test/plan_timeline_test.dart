import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/models/day_plan.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/screens/today/plan_timeline.dart';

void main() {
  late ScrollController scroll;
  late List<String> events;
  setUp(() {
    scroll = ScrollController();
    events = [];
  });
  tearDown(() => scroll.dispose());

  Future<void> showDay(
    WidgetTester tester, {
    int? now,
    bool history = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          floatingActionButton: const Draggable<String>(
            data: 'h:b',
            feedback: Text('散步'),
            child: Icon(Icons.drag_indicator),
          ),
          body: PlanTimeline(
            controller: scroll,
            topInset: 0,
            now: now,
            readOnly: history,
            blocks: const [
              PlanBlock(0, 45, name: '单项', keys: ['t:a']),
              PlanBlock(60, 150, name: '展开', keys: ['t:a', 'h:b']),
              PlanBlock(150, 180, name: '收起', keys: ['t:a', 'h:b']),
            ],
            items: {
              't:a': TodayItem(
                id: 'a',
                title: '阅读',
                isHabit: false,
                completed: history,
              ),
              'h:b': TodayItem(
                id: 'b',
                title: '散步',
                isHabit: true,
                completed: false,
              ),
            },
            onReady: () {},
            onAdd: (_) => events.add('新增'),
            onEdit: (_) => events.add('编辑'),
            onDrop: (_, _) => events.add('分配'),
            onChange: (_, _) => events.add('移动'),
            onChecklist: (block) => events.add(block.name),
            onComplete: history || now != null ? (_) => events.add('勾选') : null,
          ),
        ),
      ),
    );
  }

  testWidgets('未来日期隐藏当前时间，可编辑时段，单项和多项均不能勾选', (tester) async {
    await showDay(tester, now: 7);
    expect(find.text('00:07'), findsOneWidget);
    expect(find.text('00:00'), findsNothing);
    await tester.tap(find.byType(Checkbox).first);
    expect(events, ['勾选']);
    events.clear();

    await showDay(tester);
    expect(find.text('00:07'), findsNothing);
    expect(find.text('00:00'), findsOneWidget);
    final boxes = find.byType(Checkbox);
    expect(boxes, findsNWidgets(3));
    for (final box in tester.widgetList<Checkbox>(boxes)) {
      expect(box.onChanged, isNull);
      expect(box.semanticLabel, isNot(contains('完成')));
      await tester.tap(find.byWidget(box));
    }
    expect(events, isEmpty);
    await tester.tap(find.text('单项'));
    await tester.tapAt(const Offset(220, 450));
    await tester.tap(find.text('0/2'));
    await tester.drag(
      find.byIcon(Icons.drag_indicator),
      const Offset(-260, -100),
    );
    expect(events, ['编辑', '新增', '收起', '分配']);
  });

  testWidgets('历史时段仅可查看清单和滚动，不响应新增、拖动或勾选', (tester) async {
    await showDay(tester, history: true);
    final completed = find.byType(Checkbox).first;
    expect(tester.widget<Checkbox>(completed).value, isTrue);
    expect(tester.widget<Checkbox>(completed).onChanged, isNull);
    await tester.tap(completed);
    await tester.tapAt(const Offset(220, 450));
    await tester.drag(
      find.byIcon(Icons.drag_indicator),
      const Offset(-260, -100),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('单项')),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveBy(const Offset(0, 60));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-start-0')), findsNothing);
    expect(events, isEmpty);
    await tester.tap(find.text('单项'));
    await tester.tap(find.text('1/2'));
    expect(events, ['单项', '收起']);
    await tester.drag(find.text('展开'), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
  });
}
