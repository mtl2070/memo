import '../core/constants.dart';
import '../database/database_helper.dart';

class TrashItem {
  TrashItem({
    required this.id,
    required this.type,
    required this.title,
    required this.deletedAt,
    this.subtitle,
  });

  final String id;
  final String type;
  final String title;
  final int deletedAt;
  final String? subtitle;
}

class TrashRepository {
  TrashRepository(this._db);

  final DatabaseHelper _db;

  Future<List<TrashItem>> getAllTrashItems() async {
    final db = await _db.database;
    final items = <TrashItem>[];

    final goals = await db.query(
      'goals',
      where: 'deleted_at IS NOT NULL',
      orderBy: 'deleted_at DESC',
    );
    for (final row in goals) {
      items.add(
        TrashItem(
          id: row['id'] as String,
          type: 'goal',
          title: row['name'] as String,
          deletedAt: row['deleted_at'] as int,
        ),
      );
    }

    final tasks = await db.query(
      'tasks',
      where: 'deleted_at IS NOT NULL',
      orderBy: 'deleted_at DESC',
    );
    for (final row in tasks) {
      items.add(
        TrashItem(
          id: row['id'] as String,
          type: 'task',
          title: row['title'] as String,
          deletedAt: row['deleted_at'] as int,
        ),
      );
    }

    final habits = await db.query(
      'habit_tasks',
      where: 'deleted_at IS NOT NULL AND deleted_by_goal = 0',
      orderBy: 'deleted_at DESC',
    );
    for (final row in habits) {
      items.add(
        TrashItem(
          id: row['id'] as String,
          type: 'habit',
          title: row['title'] as String,
          deletedAt: row['deleted_at'] as int,
        ),
      );
    }

    items.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return items;
  }

  Future<void> restore(String type, String id) async {
    final db = await _db.database;
    switch (type) {
      case 'goal':
        await db.transaction((txn) async {
          await txn.update(
            'goals',
            {'deleted_at': null},
            where: 'id = ?',
            whereArgs: [id],
          );
          await txn.update(
            'habit_tasks',
            {'deleted_at': null, 'deleted_by_goal': 0},
            where: 'goal_id = ? AND deleted_by_goal = 1',
            whereArgs: [id],
          );
        });
      case 'task':
        await db.update(
          'tasks',
          {'deleted_at': null},
          where: 'id = ?',
          whereArgs: [id],
        );
      case 'habit':
        final rows = await db.rawQuery(
          '''
          SELECT g.deleted_at AS goal_deleted_at
          FROM habit_tasks h
          INNER JOIN goals g ON g.id = h.goal_id
          WHERE h.id = ?
          LIMIT 1
        ''',
          [id],
        );
        if (rows.isEmpty || rows.first['goal_deleted_at'] != null) {
          throw StateError('请先恢复该习惯所属的目标');
        }
        await db.update(
          'habit_tasks',
          {'deleted_at': null, 'deleted_by_goal': 0},
          where: 'id = ?',
          whereArgs: [id],
        );
    }
  }

  Future<void> permanentlyDelete(String type, String id) async {
    final db = await _db.database;
    switch (type) {
      case 'goal':
        final goal = await db.query(
          'goals',
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (goal.isEmpty) return;
        await db.transaction((txn) async {
          await txn.delete('phases', where: 'goal_id = ?', whereArgs: [id]);
          final habits = await txn.query(
            'habit_tasks',
            where: 'goal_id = ?',
            whereArgs: [id],
          );
          for (final habit in habits) {
            await txn.delete(
              'habit_completions',
              where: 'habit_id = ?',
              whereArgs: [habit['id']],
            );
          }
          await txn.delete(
            'habit_tasks',
            where: 'goal_id = ?',
            whereArgs: [id],
          );
          await txn.delete('goals', where: 'id = ?', whereArgs: [id]);
        });
      case 'task':
        await db.delete('tasks', where: 'id = ?', whereArgs: [id]);
      case 'habit':
        await db.transaction((txn) async {
          await txn.delete(
            'habit_completions',
            where: 'habit_id = ?',
            whereArgs: [id],
          );
          await txn.delete('habit_tasks', where: 'id = ?', whereArgs: [id]);
        });
    }
  }

  Future<int> purgeExpired() async {
    final cutoff =
        DateTime.now()
            .subtract(const Duration(days: AppConstants.trashRetentionDays))
            .millisecondsSinceEpoch;

    final db = await _db.database;
    return db.transaction((txn) async {
      // 独立删除的习惯要先计数，随目标删除的习惯由外键级联清理。
      final habits = await txn.delete(
        'habit_tasks',
        where: 'deleted_at < ? AND deleted_by_goal = 0',
        whereArgs: [cutoff],
      );
      final tasks = await txn.delete(
        'tasks',
        where: 'deleted_at < ?',
        whereArgs: [cutoff],
      );
      final goals = await txn.delete(
        'goals',
        where: 'deleted_at < ?',
        whereArgs: [cutoff],
      );
      return habits + tasks + goals;
    });
  }
}
