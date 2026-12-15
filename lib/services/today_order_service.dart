import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import '../core/enums.dart';
import '../models/models.dart';

enum _OrderGroup { newlyOverdue, dueToday, starting, overdue, regular }

class TodayOrderService {
  static const _orderKey = AppConstants.prefTodayOrder;
  Future<void> _pendingWrite = Future<void>.value();

  static String itemKey(TodayItem item) =>
      '${item.isHabit ? 'h' : 't'}:${item.id}';

  Future<List<String>> loadOrderKeys() async {
    await _pendingWrite;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_orderKey) ?? const [];
  }

  Future<void> _updateOrder(List<String> Function(List<String>) update) {
    final write = _pendingWrite.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getStringList(_orderKey) ?? const <String>[];
      final next = update(keys);
      if (!identical(next, keys)) await prefs.setStringList(_orderKey, next);
    });
    _pendingWrite = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<void> removeItemKey(TodayItem item) {
    final target = itemKey(item);
    return _updateOrder((keys) {
      if (!keys.contains(target)) return keys;
      return keys.where((key) => key != target).toList();
    });
  }

  List<TodayItem> applyOrder(List<TodayItem> items, List<String> orderKeys) {
    final manual = _manualOrder(items, orderKeys);
    final result = <TodayItem>[];
    for (final group in _OrderGroup.values) {
      final members = manual.where((item) => _group(item) == group).toList();
      if (_newColor(group)) {
        members.sort((a, b) {
          final created = (a.createdAt ?? 0).compareTo(b.createdAt ?? 0);
          return created != 0 ? created : a.id.compareTo(b.id);
        });
      }
      result.addAll(members);
    }
    return result;
  }

  static _OrderGroup _group(TodayItem item) {
    if (item.justTurnedOverdue) return _OrderGroup.newlyOverdue;
    if (item.isDueToday) return _OrderGroup.dueToday;
    if (item.startsToday) return _OrderGroup.starting;
    if (item.isOverdue) return _OrderGroup.overdue;
    return _OrderGroup.regular;
  }

  static bool _newColor(_OrderGroup group) =>
      group == _OrderGroup.newlyOverdue || group == _OrderGroup.dueToday;

  static int dragTarget(List<TodayItem> items, int from, int to) {
    final group = _group(items[from]);
    if (_newColor(group)) return from;
    final first = items.indexWhere((item) => _group(item) == group);
    final last = items.lastIndexWhere((item) => _group(item) == group);
    return to.clamp(first, last);
  }

  Future<void> saveGroupOrder(List<TodayItem> displayed, TodayItem moved) {
    final group = _group(moved);
    final members = displayed.where((item) => _group(item) == group).toList();
    return _updateOrder((keys) {
      // 仅替换被拖动分组在原有排序中的位置，保留临时置顶前的相对顺序。
      var index = 0;
      final base = _manualOrder(displayed, keys);
      final reordered = [
        for (final item in base)
          itemKey(_group(item) == group ? members[index++] : item),
      ];
      // 保留今天未展示的习惯、待办在已保存顺序中的位置。
      final visible = reordered.toSet();
      index = 0;
      return [
        for (final key in keys)
          if (visible.contains(key)) reordered[index++] else key,
        ...reordered.skip(index),
      ];
    });
  }

  static List<TodayItem> _manualOrder(
    List<TodayItem> items,
    List<String> orderKeys,
  ) {
    if (orderKeys.isEmpty) {
      return defaultSort(List<TodayItem>.from(items));
    }

    final remaining = {for (final item in items) itemKey(item): item};
    final ordered = <TodayItem>[];

    for (final key in orderKeys) {
      final item = remaining.remove(key);
      if (item != null) {
        ordered.add(item);
      }
    }

    if (remaining.isNotEmpty) {
      final newItems = defaultSort(remaining.values.toList());
      for (final item in newItems.reversed) {
        insertNewItem(ordered, item);
      }
    }

    return ordered;
  }

  /// 待办按优先级 + 创建时间，习惯固定排在待办之后。
  static List<TodayItem> defaultSort(List<TodayItem> items) {
    final tasks = items.where((item) => !item.isHabit).toList();
    final habits = items.where((item) => item.isHabit).toList();

    tasks.sort((a, b) {
      if (a.priority != null && b.priority != null) {
        final priorityCompare = a.priority!.index.compareTo(b.priority!.index);
        if (priorityCompare != 0) return priorityCompare;
      }
      return (b.createdAt ?? 0).compareTo(a.createdAt ?? 0);
    });

    habits.sort((a, b) => (b.createdAt ?? 0).compareTo(a.createdAt ?? 0));

    return [...tasks, ...habits];
  }

  /// 新项插入默认位置：待办进优先级组顶部，习惯进习惯区顶部。
  static void insertNewItem(List<TodayItem> ordered, TodayItem item) {
    ordered.insert(findInsertIndex(ordered, item), item);
  }

  static int findInsertIndex(List<TodayItem> ordered, TodayItem item) {
    if (item.isHabit) {
      final habitIndex = ordered.indexWhere((entry) => entry.isHabit);
      return habitIndex == -1 ? ordered.length : habitIndex;
    }

    final taskEnd = ordered.indexWhere((entry) => entry.isHabit);
    final end = taskEnd == -1 ? ordered.length : taskEnd;
    final targetPriority = item.priority?.index ?? TaskPriority.medium.index;

    var insertAt = 0;
    for (var i = 0; i < end; i++) {
      final priority = ordered[i].priority;
      if (priority != null && priority.index < targetPriority) {
        insertAt = i + 1;
      }
    }
    return insertAt.clamp(0, end);
  }
}
