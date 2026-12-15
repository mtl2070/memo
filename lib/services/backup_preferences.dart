import 'package:flutter/foundation.dart' show listEquals;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import 'notification_service.dart';

/// 只迁移用户的排序和时间设置。通知开关、系统授权及排程 ID 留在本机。
class BackupPreferences {
  BackupPreferences._(this.values);

  final Map<String, Object?> values;
  static const _keys = {
    AppConstants.prefReminderHour,
    AppConstants.prefReminderMinute,
    AppConstants.prefReminderSchedule,
    AppConstants.prefTodayOrder,
  };

  factory BackupPreferences.capture(SharedPreferences prefs) =>
      BackupPreferences.parse({for (final key in _keys) key: prefs.get(key)});

  factory BackupPreferences.parse(Object? data) {
    if (data is! Map ||
        data.length != _keys.length ||
        !_keys.every(data.containsKey)) {
      throw const FormatException('备份中的提醒或排序设置不完整');
    }
    final values = Map<String, Object?>.from(data);
    final hour = values[AppConstants.prefReminderHour];
    final minute = values[AppConstants.prefReminderMinute];
    if ((hour != null && (hour is! int || hour < 0 || hour > 23)) ||
        (minute != null && (minute is! int || minute < 0 || minute > 59))) {
      throw const FormatException('备份中的提醒时间无效');
    }
    final schedule = values[AppConstants.prefReminderSchedule];
    if (schedule != null) {
      if (schedule is! List ||
          schedule.length != 3 ||
          !schedule.every((item) => item is String) ||
          !ReminderFrequency.values.any((f) => f.name == schedule[0]) ||
          !ReminderSchedule(
            start: int.tryParse(schedule[1]) ?? -1,
            end: int.tryParse(schedule[2]) ?? -1,
          ).validWindow) {
        throw const FormatException('备份中的提醒频率或时段无效');
      }
      values[AppConstants.prefReminderSchedule] = List<String>.from(schedule);
    }
    final order = values[AppConstants.prefTodayOrder];
    if (order != null) {
      if (order is! List ||
          order.any(
            (key) =>
                key is! String ||
                key.length <= 2 ||
                !(key.startsWith('t:') || key.startsWith('h:')),
          ) ||
          order.toSet().length != order.length) {
        throw const FormatException('备份中的今日排序无效');
      }
      values[AppConstants.prefTodayOrder] = List<String>.from(order);
    }
    return BackupPreferences._(values);
  }

  Future<void> apply(SharedPreferences prefs) async {
    for (final entry in values.entries) {
      final key = entry.key;
      final value = entry.value;
      final existing = prefs.get(key);
      if (value == existing ||
          (value is List && existing is List && listEquals(value, existing))) {
        continue;
      }
      final saved = switch (value) {
        null => await prefs.remove(key),
        int n => await prefs.setInt(key, n),
        List<String> keys => await prefs.setStringList(key, keys),
        _ => throw StateError('设置格式无效'),
      };
      if (!saved) throw StateError('提醒或排序设置未能保存');
    }
  }
}
