import 'package:flutter/foundation.dart' show setEquals;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../core/enums.dart';
import '../database/database_helper.dart';
import '../models/models.dart';
import '../utils/date_utils.dart';

typedef TaskInsightsData = ({
  int created,
  int completed,
  int withDeadline,
  int onTime,
  double? averageMinutes,
  int open,
  int overdue,
  ({String day, String title})? oldest,
});

class TaskRepository {
  TaskRepository(this._db);

  final DatabaseHelper _db;
  static const _uuid = Uuid();
  static const _activeFilter = 'deleted_at IS NULL';

  Future<TaskInsightsData> insights(int days, {DateTime? asOf}) async {
    final db = await _db.database;
    final now = asOf ?? DateTime.now();
    final start = DateTime(now.year, now.month, now.day - days + 1);
    final end = DateTime(now.year, now.month, now.day + 1);
    final today = DateUtilsHelper.todayString(now);
    final row = (await db.rawQuery(
      '''
      WITH period AS (
        SELECT *, COALESCE(completed_date,date(completed_at/1000,'unixepoch','localtime')) AS done_day
        FROM tasks WHERE $_activeFilter
      ), flags AS (
        SELECT *, (completed=1 AND done_day BETWEEN ? AND ?) AS done,
          (completed=0 AND (start_date IS NULL OR start_date <= ?)) AS active
        FROM period
      )
      SELECT COUNT(CASE WHEN created_at >= ? AND created_at < ? THEN 1 END) AS created,
        COUNT(CASE WHEN done THEN 1 END) AS finished,
        COUNT(CASE WHEN done AND due_date IS NOT NULL THEN 1 END) AS due,
        COUNT(CASE WHEN done AND done_day<=due_date THEN 1 END) AS on_time,
        AVG(CASE WHEN done AND completed_at>=created_at THEN (completed_at-created_at)/60000.0 END) AS duration,
        COUNT(CASE WHEN active THEN 1 END) AS open,
        COUNT(CASE WHEN active AND due_date<? THEN 1 END) AS late
      FROM flags
    ''',
      [
        DateUtilsHelper.todayString(start),
        today,
        today,
        start.millisecondsSinceEpoch,
        end.millisecondsSinceEpoch,
        today,
      ],
    )).single;
    final oldest = (await db.rawQuery(
      '''
      SELECT title, MAX(COALESCE(start_date,''),date(created_at/1000,'unixepoch','localtime')) AS day
      FROM tasks WHERE $_activeFilter AND completed = 0 AND (start_date IS NULL OR start_date<=?)
      ORDER BY day, created_at, id LIMIT 1
    ''',
      [today],
    )).firstOrNull;
    return (
      created: row['created'] as int,
      completed: row['finished'] as int,
      withDeadline: row['due'] as int,
      onTime: row['on_time'] as int,
      averageMinutes: (row['duration'] as num?)?.toDouble(),
      open: row['open'] as int,
      overdue: row['late'] as int,
      oldest: oldest == null || oldest['day'] == null
          ? null
          : (title: oldest['title'] as String, day: oldest['day'] as String),
    );
  }

  Future<({int total, int completed})> countTasks() async {
    final db = await _db.database;
    final row = (await db.rawQuery(
      'SELECT COUNT(*) AS total, COALESCE(SUM(completed),0) AS done FROM tasks WHERE $_activeFilter',
    )).single;
    return (total: row['total'] as int, completed: row['done'] as int);
  }

  Future<List<Task>> getAllTasks({bool? completed}) async {
    final db = await _db.database;
    String? where = _activeFilter;
    List<Object?>? whereArgs;
    if (completed != null) {
      where = '$_activeFilter AND completed = ?';
      whereArgs = [completed ? 1 : 0];
    }
    final rows = await db.query(
      'tasks',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'completed ASC, due_date IS NULL, due_date ASC, created_at DESC',
    );
    return _mapTasksWithTags(db, rows);
  }

  Future<List<Task>> getTasksForToday(String today) async {
    final db = await _db.database;
    final rows = await db.query(
      'tasks',
      where:
          '''
        $_activeFilter
        AND completed = 0
        AND (start_date IS NULL OR start_date <= ?)
      ''',
      whereArgs: [today],
      orderBy:
          "CASE priority WHEN 'high' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END, created_at DESC",
    );
    return _mapTasksWithTags(db, rows);
  }

  Future<int> countTodayTasksCompletedOn(String date) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(*) AS count
      FROM tasks
      WHERE $_activeFilter AND completed = 1 AND completed_date = ?
        AND (start_date IS NULL OR start_date <= ?)
      ''',
      [date, date],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<List<Task>> getFutureTasks(String today) async {
    final db = await _db.database;
    final rows = await db.query(
      'tasks',
      where: '$_activeFilter AND completed = 0 AND start_date > ?',
      whereArgs: [today],
      orderBy: 'start_date ASC, created_at ASC, id ASC',
    );
    return _mapTasksWithTags(db, rows);
  }

  Future<List<Task>> getCompletedTasks() async {
    final db = await _db.database;
    final rows = await db.query(
      'tasks',
      where: '$_activeFilter AND completed = 1',
      orderBy: 'completed_date DESC, completed_at DESC',
    );
    return _mapTasksWithTags(db, rows);
  }

  Future<List<Task>> getTasksByGoalId(String goalId) async {
    final db = await _db.database;
    final rows = await db.query(
      'tasks',
      where: 'goal_id = ? AND $_activeFilter',
      whereArgs: [goalId],
      orderBy: 'completed ASC, created_at DESC',
    );
    return _mapTasksWithTags(db, rows);
  }

  Future<Task?> getTaskById(String id) async =>
      _readTask(await _db.database, id);

  Future<Task?> _readTask(DatabaseExecutor db, String id) async {
    final rows = await db.query(
      'tasks',
      where: 'id = ? AND $_activeFilter',
      whereArgs: [id],
    );
    if (rows.isEmpty) return null;
    final tasks = await _mapTasksWithTags(db, rows);
    return tasks.first;
  }

  Future<void> insertTask(Task task) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.insert('tasks', task.toMap());
      await _syncTags(txn, task.id, task.normalizedTags);
    });
  }

  Future<void> updateTask(Task task) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final current = await _readTask(txn, task.id);
      if (current == null) throw StateError('这条待办已移除');
      if (current.hasSameContent(task)) return;
      await txn.update(
        'tasks',
        {
          ...task.editableFields,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [task.id],
      );
      if (!setEquals(current.normalizedTags, task.normalizedTags)) {
        await txn.delete(
          'task_tag_links',
          where: 'task_id = ?',
          whereArgs: [task.id],
        );
        await _syncTags(txn, task.id, task.normalizedTags);
      }
    });
  }

  Future<void> toggleComplete(Task task) async {
    await setCompleted(task.id, !task.completed);
  }

  Future<void> setCompleted(String id, bool completed) async {
    final db = await _db.database;
    await db.update(
      'tasks',
      {
        'completed': completed ? 1 : 0,
        'completed_at': completed
            ? DateTime.now().millisecondsSinceEpoch
            : null,
        'completed_date': completed ? DateUtilsHelper.todayString() : null,
      },
      where: 'id = ? AND $_activeFilter AND completed <> ?',
      whereArgs: [id, completed ? 1 : 0],
    );
  }

  Future<void> deleteTask(String id) async {
    final db = await _db.database;
    await db.update(
      'tasks',
      {'deleted_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<String>> getAllTagNames() async {
    final db = await _db.database;
    final rows = await db.query('tags', orderBy: 'name ASC');
    return rows.map((r) => r['name'] as String).toList();
  }

  Future<String> createTask({
    required String title,
    String description = '',
    String? startDate,
    String? dueDate,
    TaskPriority priority = TaskPriority.medium,
    String? goalId,
    List<String> tags = const [],
  }) async {
    final task = Task(
      id: _uuid.v4(),
      title: title,
      description: description,
      startDate: startDate,
      dueDate: dueDate,
      priority: priority,
      goalId: goalId,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      tags: tags,
    );
    await insertTask(task);
    return task.id;
  }

  Future<List<Task>> _mapTasksWithTags(
    DatabaseExecutor db,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return [];
    final taskIds = rows.map((row) => row['id'] as String).toList();
    final tagsByTask = <String, List<String>>{};
    // Stay below the variable limit even on older mobile SQLite builds.
    for (int i = 0; i < taskIds.length; i += 500) {
      final ids = taskIds.sublist(i, (i + 500).clamp(0, taskIds.length));
      final placeholders = List.filled(ids.length, '?').join(', ');
      final tagRows = await db.rawQuery('''
        SELECT l.task_id, t.name FROM tags t
        INNER JOIN task_tag_links l ON l.tag_id = t.id
        WHERE l.task_id IN ($placeholders)
        ORDER BY t.name ASC
      ''', ids);
      for (final tagRow in tagRows) {
        final taskId = tagRow['task_id'] as String;
        tagsByTask.putIfAbsent(taskId, () => []).add(tagRow['name'] as String);
      }
    }
    return [
      for (final row in rows)
        Task.fromMap(row, tags: tagsByTask[row['id'] as String] ?? const []),
    ];
  }

  Future<void> _syncTags(
    DatabaseExecutor txn,
    String taskId,
    Set<String> tagNames,
  ) async {
    for (final name in tagNames) {
      final existing = await txn.query(
        'tags',
        where: 'name = ?',
        whereArgs: [name],
        limit: 1,
      );
      String tagId;
      if (existing.isEmpty) {
        tagId = _uuid.v4();
        await txn.insert('tags', {'id': tagId, 'name': name});
      } else {
        tagId = existing.first['id'] as String;
      }
      await txn.insert('task_tag_links', {
        'task_id': taskId,
        'tag_id': tagId,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }
}
