import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/widgets/swipe_actions.dart';

void main() {
  Widget app(
    List<String> selected, {
    double width = 350,
    double scale = 1,
    ValueChanged<String>? onTap,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final id in ['A', 'B'])
                      SwipeActions(
                        label: '待办$id',
                        onTap: onTap == null ? null : () => onTap(id),
                        actions: [
                          for (final name in ['恢复为未完成', '编辑', '移至回收站'])
                            RowAction(
                              label: name,
                              semanticLabel: '$name：待办$id',
                              icon: Icons.edit,
                              onPressed: () => selected.add('$name$id'),
                            ),
                        ],
                        child: ListTile(
                          title: Text('待办$id'),
                          trailing: Checkbox(
                            value: false,
                            onChanged: (_) => selected.add('完成$id'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'swiping reveals without moving other rows or executing an action',
    (tester) async {
      final selected = <String>[];
      await tester.pumpWidget(app(selected));
      final card = tester.getRect(find.byType(SwipeActions).first);
      await tester.tapAt(card.topRight + const Offset(-1, 1));
      await tester.pumpAndSettle();
      expect(find.byTooltip('编辑'), findsNothing);
      final lower = tester.getTopLeft(find.text('待办B'));
      final start = tester.getCenter(find.text('待办A'));
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(-35, 0));
      await drag.moveBy(const Offset(-55, 0));
      await tester.pump();
      final partialShift = start.dx - tester.getCenter(find.text('待办A')).dx;
      expect(partialShift, greaterThan(0));
      expect(partialShift, lessThanOrEqualTo(8));
      expect(tester.getTopLeft(find.text('待办B')), lower);
      await drag.up();
      await tester.pumpAndSettle();
      expect(selected, isEmpty);
      final openedTitle = tester.getRect(find.text('待办A'));
      expect(openedTitle.left, greaterThanOrEqualTo(card.left));
      expect(start.dx - openedTitle.center.dx, lessThanOrEqualTo(8));
      expect(tester.getRect(find.byType(SwipeActions).first), card);
      expect(find.text('移至回收站'), findsNothing);
      final trash = tester.getRect(find.byTooltip('移至回收站'));
      expect(trash.width, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(trash.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      await tester.tapAt(trash.centerRight - const Offset(2, 0));
      await tester.pumpAndSettle();
      expect(selected, ['移至回收站A']);
    },
  );

  testWidgets(
    'a short pull settles closed and a reverse swipe closes an open row',
    (tester) async {
      final selected = <String>[];
      await tester.pumpWidget(app(selected));
      final start = tester.getCenter(find.text('待办A'));
      final row = find.byType(SwipeActions).first;
      final pull = await tester.startGesture(start);
      await pull.moveBy(const Offset(-20, 0));
      await pull.moveBy(const Offset(-22, 0));
      await tester.pump();
      final partial = tester.getCenter(find.text('待办A')).dx;
      expect(partial, lessThan(start.dx));
      await tester.pump(const Duration(milliseconds: 250));
      await pull.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(tester.getCenter(find.text('待办A')).dx, greaterThan(partial));
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('待办A')), start);
      expect(find.byTooltip('编辑'), findsNothing);

      await tester.fling(row, const Offset(-80, 0), 600);
      await tester.pumpAndSettle();
      expect(find.byTooltip('编辑'), findsOneWidget);
      await tester.fling(row, const Offset(80, 0), 600);
      await tester.pumpAndSettle();
      expect(find.byTooltip('编辑'), findsNothing);
      expect(selected, isEmpty);
    },
  );

  testWidgets('large text actions remain reachable and identify the record', (
    tester,
  ) async {
    final selected = <String>[];
    await tester.pumpWidget(app(selected, width: 240, scale: 2));
    await tester.drag(find.text('待办B'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(selected, ['编辑B']);
  });

  testWidgets(
    'keyboard activation opens details and the context-menu key reveals actions',
    (tester) async {
      final selected = <String>[];
      await tester.pumpWidget(app(selected, onTap: selected.add));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, ['A']);
      expect(find.byTooltip('编辑'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.byTooltip('编辑'), findsOneWidget);
      expect(selected, ['A']);
    },
  );

  testWidgets(
    'keyboard and screen reader can reach an object-specific action',
    (tester) async {
      final selected = <String>[];
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(app(selected));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byTooltip('编辑'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byTooltip('编辑'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, ['恢复为未完成A']);
      final node = tester.getSemantics(find.bySemanticsLabel('待办B').first);
      final action = node
          .getSemanticsData()
          .customSemanticsActionIds!
          .map(CustomSemanticsAction.getAction)
          .whereType<CustomSemanticsAction>()
          .firstWhere((action) => action.label == '编辑：待办B');
      node.owner!.performAction(
        node.id,
        SemanticsAction.customAction,
        CustomSemanticsAction.getIdentifier(action),
      );
      await tester.pump();
      expect(selected, ['恢复为未完成A', '编辑B']);
      handle.dispose();
    },
  );
}
