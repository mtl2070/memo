import 'package:sqflite/sqflite.dart';

import '../core/enums.dart';
import '../database/database_helper.dart';
import '../models/achievement.dart';
import '../repositories/habit_repository.dart';

class AchievementService {
  AchievementService(this._db);

  final DatabaseHelper _db;

  Future<StreakInfo> loadStreakInfo() async {
    final activeDays = await _loadActiveDays();
    final current = _currentStreak(activeDays);
    final longest = _longestStreak(activeDays);
    final db = await _db.database;
    final completedGoals =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM goals WHERE status = ? AND deleted_at IS NULL',
            [GoalStatus.completed.name],
          ),
        ) ??
        0;
    final completedTasks =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM tasks WHERE completed = 1 AND deleted_at IS NULL',
          ),
        ) ??
        0;

    final candidates = <AchievementBadge>[
      _badge('streak_3', '连续 3 天', '坚持打卡 3 天', longest >= 3, '🔥'),
      _badge('streak_7', '连续 7 天', '坚持打卡 7 天', longest >= 7, '⭐'),
      _badge('streak_14', '连续 14 天', '坚持打卡 14 天', longest >= 14, '💪'),
      _badge('streak_30', '连续 30 天', '坚持打卡 30 天', longest >= 30, '🏆'),
      _badge('tasks_10', '待办达人', '累计完成 10 个待办', completedTasks >= 10, '✅'),
      _badge('goal_1', '目标达成', '完成第一个长期目标', completedGoals >= 1, '🎯'),
    ];
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final badge in candidates.where((badge) => badge.unlocked)) {
      await db.insert('unlocked_achievements', {
        'id': badge.id,
        'unlocked_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    final unlockedRows = await db.query('unlocked_achievements');
    final unlockedIds = unlockedRows.map((row) => row['id'] as String).toSet();
    final badges = candidates
        .map(
          (badge) => _badge(
            badge.id,
            badge.title,
            badge.description,
            unlockedIds.contains(badge.id),
            badge.icon,
          ),
        )
        .toList();

    return StreakInfo(
      currentStreak: current,
      longestStreak: longest,
      badges: badges,
    );
  }

  AchievementBadge _badge(
    String id,
    String title,
    String description,
    bool unlocked,
    String icon,
  ) {
    return AchievementBadge(
      id: id,
      title: title,
      description: description,
      unlocked: unlocked,
      icon: icon,
    );
  }

  Future<Set<String>> _loadActiveDays() async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT DISTINCT completed_date
      FROM (${HabitRepository.activitySql})
      WHERE completed_date != ''
    ''');
    return {for (final row in rows) row['completed_date'] as String};
  }

  int _currentStreak(Set<String> activeDays) {
    if (activeDays.isEmpty) return 0;
    var streak = 0;
    final now = DateTime.now();
    var day = DateTime.utc(now.year, now.month, now.day);
    if (!activeDays.contains(_dateKey(day))) {
      day = DateTime.utc(day.year, day.month, day.day - 1);
    }
    while (true) {
      final key = _dateKey(day);
      if (!activeDays.contains(key)) break;
      streak++;
      day = DateTime.utc(day.year, day.month, day.day - 1);
    }
    return streak;
  }

  int _longestStreak(Set<String> activeDays) {
    if (activeDays.isEmpty) return 0;
    final sorted = activeDays.map(_utcDate).toList()..sort();
    var longest = 1;
    var current = 1;
    for (var i = 1; i < sorted.length; i++) {
      final diff = sorted[i].difference(sorted[i - 1]).inDays;
      if (diff == 1) {
        current++;
        if (current > longest) longest = current;
      } else if (diff > 1) {
        current = 1;
      }
    }
    return longest;
  }

  DateTime _utcDate(String value) {
    final parts = value.split('-').map(int.parse).toList();
    return DateTime.utc(parts[0], parts[1], parts[2]);
  }

  String _dateKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}
