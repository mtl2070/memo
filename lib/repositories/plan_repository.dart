import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart';
import '../models/day_plan.dart';
import '../models/models.dart';
import 'habit_repository.dart';

class PlanTemplate {
  const PlanTemplate(this.name, this.blocks, this.days);
  final String name;
  final List<PlanBlock> blocks;
  final Set<int> days;
}

class PlanRepository {
  PlanRepository(this._db);
  final DatabaseHelper _db;

  // 查看过去的日期时只读取原安排，不把现在的星期模板补写到历史中。
  Future<List<PlanBlock>> loadSavedDay(String date) async =>
      await _savedDay(await _db.database, date) ?? const [];

  Future<List<PlanBlock>?> _savedDay(DatabaseExecutor db, String date) async {
    final rows = await db.query(
      'plan_days',
      where: 'day = ?',
      whereArgs: [date],
    );
    // 已清空的日期有一条 [] 记录，与尚未安排的日期分开处理。
    if (rows.isEmpty) return null;
    return PlanBlock.decode(rows.single['blocks'] as String);
  }

  Future<List<PlanBlock>> loadDay(String date) async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final saved = await _savedDay(txn, date);
      if (saved != null) return saved;
      final rows = await txn.rawQuery(
        '''
        SELECT t.blocks FROM plan_weekdays w JOIN plan_templates t ON t.name = w.template
        WHERE w.weekday = ?
      ''',
        [DateTime.parse(date).weekday],
      );
      if (rows.isEmpty) return <PlanBlock>[];
      final blocks = PlanBlock.decode(
        rows.single['blocks'] as String,
        template: true,
      );
      await _writeDay(txn, date, blocks);
      return blocks;
    });
  }

  Future<void> saveDay(String date, List<PlanBlock> blocks) async =>
      _writeDay(await _db.database, date, blocks);

  Future<void> _writeDay(
    DatabaseExecutor db,
    String date,
    List<PlanBlock> blocks,
  ) async {
    await db.insert('plan_days', {
      'day': date,
      'blocks': PlanBlock.encode(blocks),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<TodayItem>> completedOn(String date) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      'SELECT * FROM (${HabitRepository.activitySql}) WHERE completed_date = ?',
      [date],
    );
    return [
      for (final row in rows)
        TodayItem(
          id: row['id'] as String,
          title: row['title'] as String,
          completed: true,
          isHabit: row['is_habit'] == 1,
          goalName: row['goal_name'] as String?,
        ),
    ];
  }

  // 只补回已安排的普通待办，不能把前一天的习惯打卡带到新的一天。
  Future<List<TodayItem>> completedBefore(
    String date,
    Set<String> assigned,
  ) async {
    final keys = assigned.where((key) => key.startsWith('t:')).toSet();
    final tasks = await historicalItems(date, keys);
    return tasks.where((item) => item.completedEarly).toList();
  }

  // 历史时间段保留原事项，即使待办后来才完成或习惯已经暂停。
  Future<List<TodayItem>> historicalItems(
    String date,
    Set<String> assigned,
  ) async {
    if (assigned.isEmpty) return const [];
    final db = await _db.database;
    final items = <TodayItem>[];
    for (final isHabit in [false, true]) {
      final prefix = isHabit ? 'h:' : 't:';
      final ids = [
        for (final key in assigned)
          if (key.startsWith(prefix)) key.substring(2),
      ];
      // 分批读取，避免超过旧版 SQLite 的绑定参数上限。
      for (var i = 0; i < ids.length; i += 500) {
        final batch = ids.sublist(i, (i + 500).clamp(0, ids.length));
        final placeholders = List.filled(batch.length, '?').join(',');
        final rows = await db.rawQuery(
          isHabit
              ? '''
                SELECT h.id, h.title, g.name AS goal_name, c.date AS done_date
                FROM habit_tasks h
                JOIN goals g ON g.id = h.goal_id AND g.deleted_at IS NULL
                LEFT JOIN habit_completions c ON c.habit_id = h.id AND c.date = ?
                WHERE h.deleted_at IS NULL AND h.id IN ($placeholders)
              '''
              : '''
                SELECT t.id, t.title, g.name AS goal_name,
                       CASE WHEN t.completed = 1 THEN COALESCE(NULLIF(t.completed_date, ''),
                         date(t.completed_at / 1000, 'unixepoch', 'localtime')) END AS done_date
                FROM tasks t
                LEFT JOIN goals g ON g.id = t.goal_id AND g.deleted_at IS NULL
                WHERE t.deleted_at IS NULL AND t.id IN ($placeholders)
              ''',
          [if (isHabit) date, ...batch],
        );
        for (final row in rows) {
          final doneDate = row['done_date'] as String?;
          final early =
              !isHabit && doneDate != null && doneDate.compareTo(date) < 0;
          items.add(
            TodayItem(
              id: row['id'] as String,
              title: row['title'] as String,
              completed: early || doneDate == date,
              completedEarly: early,
              isHabit: isHabit,
              goalName: row['goal_name'] as String?,
            ),
          );
        }
      }
    }
    return items;
  }

  Future<List<PlanTemplate>> templates() async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final week = await txn.query('plan_weekdays', orderBy: 'weekday');
      return [
        for (final row in await txn.query('plan_templates', orderBy: 'name'))
          PlanTemplate(
            row['name'] as String,
            PlanBlock.decode(row['blocks'] as String, template: true),
            {
              for (final entry in week)
                if (entry['template'] == row['name']) entry['weekday'] as int,
            },
          ),
      ];
    });
  }

  Future<void> saveTemplate(
    PlanTemplate template, {
    String? previousName,
  }) async {
    if (template.name.trim().isEmpty) throw const FormatException('请填写模板名称');
    final db = await _db.database;
    final values = {
      'name': template.name,
      'blocks': PlanBlock.encode(template.blocks, template: true),
    };
    await db.transaction((txn) async {
      if (previousName == null) {
        await txn.insert('plan_templates', values);
      } else {
        final count = await txn.update(
          'plan_templates',
          values,
          where: 'name = ?',
          whereArgs: [previousName],
        );
        if (count != 1) throw StateError('模板已移除');
        await txn.delete(
          'plan_weekdays',
          where: 'template = ?',
          whereArgs: [template.name],
        );
      }
      for (final day in template.days) {
        await txn.insert('plan_weekdays', {
          'weekday': day,
          'template': template.name,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> deleteTemplate(String name) async {
    final db = await _db.database;
    await db.delete('plan_templates', where: 'name = ?', whereArgs: [name]);
  }
}
