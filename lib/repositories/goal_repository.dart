import 'package:uuid/uuid.dart';

import '../core/enums.dart';
import '../database/database_helper.dart';
import '../models/models.dart';

class GoalRepository {
  GoalRepository(this._db);

  final DatabaseHelper _db;
  static const _uuid = Uuid();

  static const _activeFilter = 'deleted_at IS NULL';

  Future<List<Goal>> getAllGoals() async {
    final db = await _db.database;
    final rows = await db.query(
      'goals',
      where: _activeFilter,
      orderBy: 'created_at DESC',
    );
    return rows.map(Goal.fromMap).toList();
  }

  Future<Goal?> getGoalById(String id) async {
    final db = await _db.database;
    final rows = await db.query(
      'goals',
      where: 'id = ? AND $_activeFilter',
      whereArgs: [id],
    );
    if (rows.isEmpty) return null;
    return Goal.fromMap(rows.first);
  }

  Future<void> insertGoal(Goal goal) async {
    final db = await _db.database;
    await db.insert('goals', goal.toMap());
  }

  Future<void> updateGoal(Goal goal) async {
    final db = await _db.database;
    await db.update(
      'goals',
      goal.toMap(),
      where: 'id = ?',
      whereArgs: [goal.id],
    );
  }

  Future<void> deleteGoal(String id, {bool deleteRelated = true}) async {
    final db = await _db.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.update(
        'goals',
        {'deleted_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleteRelated) {
        await txn.update(
          'habit_tasks',
          {'deleted_at': now, 'deleted_by_goal': 1},
          where: 'goal_id = ? AND deleted_at IS NULL',
          whereArgs: [id],
        );
      }
    });
  }

  Future<List<Phase>> getPhasesByGoalId(String goalId) async {
    final db = await _db.database;
    final rows = await db.query(
      'phases',
      where: 'goal_id = ?',
      whereArgs: [goalId],
      orderBy: 'sort_order ASC, start_date ASC',
    );
    return rows.map(Phase.fromMap).toList();
  }

  Future<Map<String, ({int total, int completed})>> phaseCounts() async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT goal_id, COUNT(*) AS total, SUM(completed) AS completed
      FROM phases GROUP BY goal_id
    ''');
    return {
      for (final row in rows)
        row['goal_id'] as String: (
          total: row['total'] as int,
          completed: row['completed'] as int,
        ),
    };
  }

  Future<void> insertPhase(Phase phase) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final maxRows = await txn.rawQuery(
        'SELECT MAX(sort_order) AS max_order FROM phases WHERE goal_id = ?',
        [phase.goalId],
      );
      final maxOrder = maxRows.first['max_order'] as int?;
      final row = phase.copyWith(sortOrder: (maxOrder ?? -1) + 1).toMap();
      await txn.insert('phases', row);
    });
  }

  Future<void> updatePhase(Phase phase) async {
    final db = await _db.database;
    await db.update(
      'phases',
      phase.toMap(),
      where: 'id = ?',
      whereArgs: [phase.id],
    );
  }

  Future<void> deletePhase(String id) async {
    final db = await _db.database;
    await db.delete('phases', where: 'id = ?', whereArgs: [id]);
  }

  Future<String> createGoal({
    required String name,
    String description = '',
    GoalDifficulty difficulty = GoalDifficulty.medium,
    String? startDate,
    String? targetDate,
  }) async {
    final goal = Goal(
      id: _uuid.v4(),
      name: name,
      description: description,
      difficulty: difficulty,
      status: GoalStatus.inProgress,
      startDate: startDate,
      targetDate: targetDate,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await insertGoal(goal);
    return goal.id;
  }

  Future<String> createPhase({
    required String goalId,
    required String name,
    String? startDate,
    String? endDate,
    int sortOrder = 0,
  }) async {
    final phase = Phase(
      id: _uuid.v4(),
      goalId: goalId,
      name: name,
      startDate: startDate,
      endDate: endDate,
      sortOrder: sortOrder,
    );
    await insertPhase(phase);
    return phase.id;
  }
}
