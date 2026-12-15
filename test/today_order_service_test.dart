import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:memo_app/core/enums.dart';
import 'package:memo_app/models/models.dart';
import 'package:memo_app/services/today_order_service.dart';

void main() {
  TodayItem task({
    required String id,
    TaskPriority priority = TaskPriority.medium,
    int createdAt = 0,
    bool startsToday = false,
    bool isDueToday = false,
    bool isOverdue = false,
    bool justTurnedOverdue = false,
  }) {
    return TodayItem(
      id: id,
      title: id,
      isHabit: false,
      completed: false,
      priority: priority,
      createdAt: createdAt,
      startsToday: startsToday,
      isDueToday: isDueToday,
      isOverdue: isOverdue,
      justTurnedOverdue: justTurnedOverdue,
    );
  }

  TodayItem habit({required String id, int createdAt = 0}) {
    return TodayItem(
      id: id,
      title: id,
      isHabit: true,
      completed: false,
      createdAt: createdAt,
    );
  }

  test(
    'defaultSort places habits after tasks and newest task first in group',
    () {
      final sorted = TodayOrderService.defaultSort([
        habit(id: 'h1', createdAt: 1),
        task(id: 'low-old', priority: TaskPriority.low, createdAt: 1),
        task(id: 'high', priority: TaskPriority.high, createdAt: 2),
        task(id: 'medium-new', priority: TaskPriority.medium, createdAt: 10),
        task(id: 'medium-old', priority: TaskPriority.medium, createdAt: 1),
      ]);

      expect(sorted.map((item) => item.id).toList(), [
        'high',
        'medium-new',
        'medium-old',
        'low-old',
        'h1',
      ]);
    },
  );

  test('insertNewItem places new medium task after all highs', () {
    final ordered = <TodayItem>[
      task(id: 'high-1', priority: TaskPriority.high, createdAt: 1),
      task(id: 'medium-old', priority: TaskPriority.medium, createdAt: 1),
      habit(id: 'h1', createdAt: 1),
    ];

    TodayOrderService.insertNewItem(
      ordered,
      task(id: 'medium-new', priority: TaskPriority.medium, createdAt: 99),
    );

    expect(ordered.map((item) => item.id).toList(), [
      'high-1',
      'medium-new',
      'medium-old',
      'h1',
    ]);
  });

  test('applyOrder keeps dragged order and inserts new items by priority', () {
    final service = TodayOrderService();
    final items = [
      task(id: 'high-1', priority: TaskPriority.high, createdAt: 1),
      task(id: 'medium-old', priority: TaskPriority.medium, createdAt: 1),
      task(id: 'medium-new', priority: TaskPriority.medium, createdAt: 99),
      habit(id: 'h1', createdAt: 1),
    ];

    final ordered = service.applyOrder(items, [
      't:high-1',
      't:medium-old',
      'h:h1',
    ]);

    expect(ordered.map((item) => item.id).toList(), [
      'high-1',
      'medium-new',
      'medium-old',
      'h1',
    ]);
  });

  test('date changes outrank manual order, with earliest creations first', () {
    final items = [
      habit(id: 'habit'),
      task(id: 'regular', priority: TaskPriority.high),
      task(id: 'starts', startsToday: true),
      task(id: 'older-red', isOverdue: true),
      task(
        id: 'yellow-new',
        createdAt: 10,
        isDueToday: true,
        startsToday: true,
      ),
      task(id: 'yellow-old', createdAt: 1, isDueToday: true),
      task(
        id: 'red-new',
        createdAt: 10,
        isOverdue: true,
        justTurnedOverdue: true,
      ),
      task(
        id: 'red-old',
        createdAt: 1,
        isOverdue: true,
        justTurnedOverdue: true,
      ),
    ];
    final sorted = TodayOrderService().applyOrder(
      items,
      items.map(TodayOrderService.itemKey).toList(),
    );

    expect(sorted.map((item) => item.id), [
      'red-old',
      'red-new',
      'yellow-old',
      'yellow-new',
      'starts',
      'older-red',
      'habit',
      'regular',
    ]);
    expect(TodayOrderService.dragTarget(sorted, 0, 6), 0);
    expect(TodayOrderService.dragTarget(sorted, 3, 2), 3);
    expect(TodayOrderService.dragTarget(sorted, 7, 1), 6);
  });

  test(
    'dragging keeps a one-day boost out of the saved manual order',
    () async {
      SharedPreferences.setMockInitialValues({
        'today_item_order': <String>['t:a', 'h:hidden', 't:b', 't:starts'],
      });
      final service = TodayOrderService();
      final a = task(id: 'a');
      final b = task(id: 'b');
      final starts = task(id: 'starts', startsToday: true);
      final items = [a, b, starts];
      expect(
        service
            .applyOrder(items, await service.loadOrderKeys())
            .map((i) => i.id),
        ['starts', 'a', 'b'],
      );

      await service.saveGroupOrder([starts, b, a], b);
      final saved = await service.loadOrderKeys();
      expect(saved, ['t:b', 'h:hidden', 't:a', 't:starts']);
      final nextDay = [a, b, task(id: 'starts')];
      expect(service.applyOrder(nextDay, saved).map((i) => i.id), [
        'b',
        'a',
        'starts',
      ]);
    },
  );
}
