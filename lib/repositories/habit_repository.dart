import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../core/enums.dart';
import '../database/database_helper.dart';
import '../models/models.dart';
import '../utils/date_utils.dart';

class HabitRepository {
  HabitRepository(this._db);

  final DatabaseHelper _db;
  static const _uuid = Uuid();
  static const _activeFilter = 'deleted_at IS NULL';

  Future<List<HabitTask>> getAllHabits() async {
    final db = await _db.database;
    final rows = await db.query(
      'habit_tasks',
      where: _activeFilter,
      orderBy: 'created_at DESC',
    );
    return rows.map(HabitTask.fromMap).toList();
  }

  Future<List<HabitTask>> getHabitsByGoalId(String goalId) async {
    final db = await _db.database;
    final rows = await db.query(
      'habit_tasks',
      where: 'goal_id = ? AND $_activeFilter',
      whereArgs: [goalId],
      orderBy: 'created_at ASC',
    );
    return rows.map(HabitTask.fromMap).toList();
  }

  Future<List<HabitTask>> getHabitsDueOn(String date) async {
    final due = await _dueHabits(date, incompleteOnly: false);
    return [for (final item in due) item.habit];
  }

  Future<List<({HabitTask habit, String goalName})>> getDueWithGoals(
    String date,
  ) => _dueHabits(date, incompleteOnly: true);

  Future<List<({HabitTask habit, String goalName})>> _dueHabits(
    String date, {
    required bool incompleteOnly,
  }) async {
    final db = await _db.database;
    final day = DateTime.parse(date);
    final tomorrow = DateTime(day.year, day.month, day.day + 1);
    final rows = await db.rawQuery(
      '''
      SELECT h.*, g.name AS goal_name,
             s.weekdays AS scheduled_days, s.paused AS scheduled_pause
      FROM habit_tasks h
      INNER JOIN goals g ON g.id = h.goal_id
      LEFT JOIN habit_schedules s ON s.habit_id = h.id AND s.effective_date = (
        SELECT MAX(effective_date) FROM habit_schedules
        WHERE habit_id = h.id AND effective_date <= ?
      )
      WHERE h.deleted_at IS NULL
        AND h.created_at < ?
        AND g.deleted_at IS NULL
        AND g.status IN ('notStarted', 'inProgress')
        AND (g.start_date IS NULL OR g.start_date <= ?)
        AND (g.target_date IS NULL OR g.target_date >= ?)
        ${incompleteOnly ? 'AND NOT EXISTS (SELECT 1 FROM habit_completions c WHERE c.habit_id = h.id AND c.date = ?)' : ''}
    ''',
      [
        date,
        tomorrow.millisecondsSinceEpoch,
        date,
        date,
        if (incompleteOnly) date,
      ],
    );
    final result = <({HabitTask habit, String goalName})>[];
    for (final row in rows) {
      final habit = HabitTask.fromMap(row);
      final days = row['scheduled_days'] as String?;
      final due = days == null
          ? isDueOn(habit, date, day.weekday)
          : row['scheduled_pause'] == 0 &&
                days.split(',').contains('${day.weekday}');
      if (due) result.add((habit: habit, goalName: row['goal_name'] as String));
    }
    return result;
  }

  bool isDueOn(HabitTask habit, String date, [int? weekday]) {
    if (habit.paused) return false;
    final effectiveWeekday = weekday ?? DateTime.parse(date).weekday;
    switch (habit.type) {
      case HabitType.daily:
        return true;
      case HabitType.weekly:
      case HabitType.custom:
        return habit.weekdays.contains(effectiveWeekday);
    }
  }

  Future<bool> wasScheduled(HabitTask habit, DateTime day) async {
    final date = DateUtilsHelper.todayString(day);
    final rows = await schedulesBetween(date, date, goalId: habit.goalId);
    return HabitSchedule.includes(habit, rows[habit.id], date, day.weekday);
  }

  Future<int> countCompletionsOn(String date) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(*) AS count
      FROM habit_completions c
      INNER JOIN habit_tasks h ON h.id = c.habit_id
      INNER JOIN goals g ON g.id = h.goal_id
      WHERE h.deleted_at IS NULL
        AND g.deleted_at IS NULL
        AND c.date = ?
      ''',
      [date],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  // 所有按日展示的列表与指标共用相同的删除过滤和本地完成日期。
  static const activitySql = '''
    SELECT t.id, t.title, t.priority, g.name AS goal_name, 0 AS is_habit,
           COALESCE(t.completed_date,
                    date(t.completed_at / 1000, 'unixepoch', 'localtime'),
                    '') AS completed_date
    FROM tasks t
    LEFT JOIN goals g ON g.id = t.goal_id AND g.deleted_at IS NULL
    WHERE t.completed = 1 AND t.deleted_at IS NULL
    UNION ALL
    SELECT h.id, h.title, NULL, g.name, 1, c.date
    FROM habit_completions c
    INNER JOIN habit_tasks h ON h.id = c.habit_id
    INNER JOIN goals g ON g.id = h.goal_id
    WHERE h.deleted_at IS NULL AND g.deleted_at IS NULL
  ''';

  Future<List<Map<String, dynamic>>> completedRecords({
    int? limit,
    int offset = 0,
  }) async {
    final db = await _db.database;
    return db.rawQuery(
      '''
      SELECT * FROM ($activitySql)
      ORDER BY completed_date DESC, is_habit,
        CASE priority WHEN 'high' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END,
        title, id
      LIMIT ? OFFSET ?
    ''',
      [limit ?? -1, offset],
    );
  }

  Future<Set<(String, String)>> completionsBetween(
    String first,
    String last, {
    String? goalId,
  }) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      SELECT c.habit_id, c.date FROM habit_completions c
      JOIN habit_tasks h ON h.id = c.habit_id
      WHERE c.date BETWEEN ? AND ? AND h.deleted_at IS NULL
      ${goalId == null ? '' : 'AND h.goal_id = ?'}
    ''',
      [first, last, ?goalId],
    );
    return {
      for (final row in rows)
        (row['habit_id'] as String, row['date'] as String),
    };
  }

  Future<Map<String, List<HabitSchedule>>> schedulesBetween(
    String first,
    String last, {
    String? goalId,
  }) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      SELECT s.* FROM habit_schedules s
      JOIN habit_tasks h ON h.id = s.habit_id
      WHERE h.deleted_at IS NULL AND s.effective_date <= ?
      AND (s.effective_date >= ? OR s.effective_date = (
        SELECT MAX(p.effective_date) FROM habit_schedules p
        WHERE p.habit_id = s.habit_id AND p.effective_date < ?
      ))
      ${goalId == null ? '' : 'AND h.goal_id = ?'}
      ORDER BY s.effective_date DESC
    ''',
      [last, first, first, ?goalId],
    );
    final byHabit = <String, List<HabitSchedule>>{};
    for (final row in rows) {
      byHabit
          .putIfAbsent(row['habit_id'] as String, () => [])
          .add(
            HabitSchedule(
              row['effective_date'] as String,
              (row['weekdays'] as String).split(',').map(int.parse).toSet(),
              row['paused'] == 1,
            ),
          );
    }
    return byHabit;
  }

  Future<bool> isCompletedOn(String habitId, String date) async {
    final db = await _db.database;
    final rows = await db.query(
      'habit_completions',
      where: 'habit_id = ? AND date = ?',
      whereArgs: [habitId, date],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> toggleCompletion(String habitId, String date) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final existing = await txn.query(
        'habit_completions',
        where: 'habit_id = ? AND date = ?',
        whereArgs: [habitId, date],
        limit: 1,
      );
      await _setCompletion(txn, habitId, date, existing.isEmpty);
    });
  }

  Future<void> setCompletion(
    String habitId,
    String date,
    bool completed,
  ) async {
    final db = await _db.database;
    await db.transaction(
      (txn) => _setCompletion(txn, habitId, date, completed),
    );
  }

  Future<void> _setCompletion(
    DatabaseExecutor db,
    String habitId,
    String date,
    bool completed,
  ) async {
    if (completed) {
      await db.insert('habit_completions', {
        'id': _uuid.v4(),
        'habit_id': habitId,
        'date': date,
        'count': 1,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    } else {
      await db.delete(
        'habit_completions',
        where: 'habit_id = ? AND date = ?',
        whereArgs: [habitId, date],
      );
    }
  }

  Future<Map<String, int>> getCompletionCountsByMonth(
    int year,
    int month,
  ) async {
    final days = await activityCounts(
      DateTime(year, month),
      DateTime(year, month + 1, 0),
    );
    return {
      for (final entry in days.entries)
        entry.key: entry.value.tasks + entry.value.habits,
    };
  }

  Future<Map<String, ({int tasks, int habits})>> activityCounts(
    DateTime first,
    DateTime last,
  ) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      SELECT completed_date, SUM(is_habit) AS habits, COUNT(*) - SUM(is_habit) AS tasks
      FROM ($activitySql)
      WHERE completed_date BETWEEN ? AND ?
      GROUP BY completed_date
    ''',
      [DateUtilsHelper.todayString(first), DateUtilsHelper.todayString(last)],
    );
    return {
      for (final row in rows)
        row['completed_date'] as String: (
          tasks: row['tasks'] as int,
          habits: row['habits'] as int,
        ),
    };
  }

  Future<void> insertHabit(HabitTask habit) async {
    final db = await _db.database;
    await db.insert('habit_tasks', habit.toMap());
  }

  Future<void> updateHabit(HabitTask habit, {DateTime? asOf}) async {
    final db = await _db.database;
    final date = DateUtilsHelper.todayString(asOf);
    final days = habit.type == HabitType.daily
        ? const [1, 2, 3, 4, 5, 6, 7]
        : (habit.weekdays.toSet().toList()..sort());
    if (days.isEmpty || days.any((d) => d < 1 || d > 7)) {
      throw ArgumentError.value(days, 'weekdays', '必须包含 1 到 7');
    }
    await db.transaction((txn) async {
      final rows = await txn.query(
        'habit_tasks',
        where: 'id = ? AND $_activeFilter',
        whereArgs: [habit.id],
      );
      if (rows.isEmpty) throw StateError('该习惯已被删除');
      final old = HabitTask.fromMap(rows.single);
      final oldDays = old.type == HabitType.daily
          ? '1,2,3,4,5,6,7'
          : old.weekdays.join(',');
      if (oldDays != days.join(',') || old.paused != habit.paused) {
        final created = DateUtilsHelper.todayString(
          DateTime.fromMillisecondsSinceEpoch(old.createdAt),
        );
        if (created.compareTo(date) < 0) {
          await txn.insert('habit_schedules', {
            'habit_id': habit.id,
            'effective_date': created,
            'weekdays': oldDays,
            'paused': old.paused ? 1 : 0,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        await txn.insert('habit_schedules', {
          'habit_id': habit.id,
          'effective_date': date,
          'weekdays': days.join(','),
          'paused': habit.paused ? 1 : 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await txn.update(
        'habit_tasks',
        habit.copyWith(weekdays: days).toMap(),
        where: 'id = ?',
        whereArgs: [habit.id],
      );
    });
  }

  Future<void> deleteHabit(String id) async {
    final db = await _db.database;
    await db.update(
      'habit_tasks',
      {'deleted_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<String> createHabit({
    required String goalId,
    required String title,
    HabitType type = HabitType.daily,
    int frequency = 1,
    List<int> weekdays = const [1, 2, 3, 4, 5, 6, 7],
  }) async {
    final normalizedWeekdays = type == HabitType.daily
        ? const [1, 2, 3, 4, 5, 6, 7]
        : (weekdays.toSet().toList()..sort());
    if (frequency < 1) {
      throw ArgumentError.value(frequency, 'frequency', '必须大于 0');
    }
    if (normalizedWeekdays.isEmpty ||
        normalizedWeekdays.any((day) => day < 1 || day > 7)) {
      throw ArgumentError.value(weekdays, 'weekdays', '必须包含 1 到 7');
    }
    final habit = HabitTask(
      id: _uuid.v4(),
      goalId: goalId,
      title: title,
      type: type,
      frequency: frequency,
      weekdays: normalizedWeekdays,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await insertHabit(habit);
    return habit.id;
  }
}

class HabitSchedule {
  const HabitSchedule(this.effectiveDate, this.weekdays, this.paused);

  final String effectiveDate;
  final Set<int> weekdays;
  final bool paused;

  static bool includes(
    HabitTask habit,
    List<HabitSchedule>? history,
    String date,
    int weekday,
  ) {
    final snapshot = history
        ?.where((s) => s.effectiveDate.compareTo(date) <= 0)
        .firstOrNull;
    if (snapshot != null) {
      return !snapshot.paused && snapshot.weekdays.contains(weekday);
    }
    return !habit.paused &&
        (habit.type == HabitType.daily || habit.weekdays.contains(weekday));
  }
}
