import '../core/enums.dart';
import '../database/database_helper.dart';
import '../utils/date_utils.dart';

enum SearchScope {
  all('全部'),
  tasks('待办'),
  open('未完成'),
  done('已完成'),
  future('未来'),
  goals('目标'),
  habits('习惯');

  const SearchScope(this.label);
  final String label;
}

enum SearchDate {
  created('创建日期'),
  start('开始日期', 'start_date'),
  due('截止日期', 'due_date'),
  completed('完成日期', 'completed_date');

  const SearchDate(this.label, [this.column]);
  final String label;
  final String? column;
}

typedef SearchGoal = ({String id, String name});
typedef SearchOptions = ({List<SearchGoal> goals, List<String> tags});
typedef SearchPeriod = ({SearchDate field, DateTime start, DateTime end});

class SearchFilters {
  const SearchFilters({this.goal, this.priority, this.tag, this.period});
  final SearchGoal? goal;
  final TaskPriority? priority;
  final String? tag;
  final SearchPeriod? period;

  bool get tasksOnly =>
      priority != null ||
      tag != null ||
      (period != null && period!.field != SearchDate.created);
}

class SearchHit {
  SearchHit.fromRow(Map<String, Object?> row)
    : scope = SearchScope.values.byName(row['kind'] as String),
      id = row['id'] as String,
      title = row['title'] as String,
      createdAt = row['created_at'] as int,
      goalId = row['goal_id'] as String?,
      goalName = row['goal_name'] as String?,
      completed = row['completed'] == 1,
      priority = row['priority'] == null
          ? null
          : TaskPriority.fromString(row['priority'] as String),
      tags = row['tags'] as String?,
      start = row['start_date'] as String?,
      due = row['due_date'] as String?,
      completedDate = row['completed_date'] as String?;

  final SearchScope scope;
  final String id;
  final String title;
  final int createdAt;
  final String? goalId;
  final String? goalName;
  final bool completed;
  final TaskPriority? priority;
  final String? tags;
  final String? start;
  final String? due;
  final String? completedDate;
}

class TaskSearchRepository {
  TaskSearchRepository(this._db);
  final DatabaseHelper _db;

  Future<SearchOptions> options() async {
    final db = await _db.database;
    final goals = await db.rawQuery(
      'SELECT id, name FROM goals WHERE deleted_at IS NULL ORDER BY name, id',
    );
    final tags = await db.rawQuery('''
      SELECT DISTINCT g.name FROM tags g
      JOIN task_tag_links l ON l.tag_id = g.id
      JOIN tasks t ON t.id = l.task_id
      WHERE t.deleted_at IS NULL ORDER BY g.name
    ''');
    return (
      goals: [
        for (final row in goals)
          (id: row['id'] as String, name: row['name'] as String),
      ],
      tags: [for (final row in tags) row['name'] as String],
    );
  }

  Future<List<SearchHit>> search({
    required String today,
    String keyword = '',
    SearchScope scope = SearchScope.all,
    SearchFilters filters = const SearchFilters(),
    int offset = 0,
    int limit = 40,
  }) async {
    final db = await _db.database;
    final sources = <String>[];
    final conditions = <String>[];
    final args = <Object?>[];
    if (scope != SearchScope.goals && scope != SearchScope.habits) {
      sources.add('''
        SELECT 'tasks' kind, t.id, t.title, t.description, t.created_at,
          g.id goal_id, g.name goal_name, t.completed, t.priority,
          t.start_date, t.due_date, t.completed_date
        FROM tasks t
        LEFT JOIN goals g ON g.id = t.goal_id AND g.deleted_at IS NULL
        WHERE t.deleted_at IS NULL
      ''');
    }
    if (!filters.tasksOnly &&
        (scope == SearchScope.all || scope == SearchScope.goals)) {
      sources.add('''
        SELECT 'goals' kind, id, name title, description, created_at,
          id goal_id, NULL goal_name, NULL completed, NULL priority,
          start_date, target_date due_date, NULL completed_date
        FROM goals WHERE deleted_at IS NULL
      ''');
    }
    if (!filters.tasksOnly &&
        (scope == SearchScope.all || scope == SearchScope.habits)) {
      sources.add('''
        SELECT 'habits' kind, h.id, h.title, '' description, h.created_at,
          g.id goal_id, g.name goal_name, NULL completed, NULL priority,
          NULL start_date, NULL due_date, NULL completed_date
        FROM habit_tasks h JOIN goals g ON g.id = h.goal_id
        WHERE h.deleted_at IS NULL AND g.deleted_at IS NULL
      ''');
    }
    if (sources.isEmpty) return [];
    if (scope == SearchScope.done) conditions.add('completed = 1');
    if (scope == SearchScope.open || scope == SearchScope.future) {
      conditions.add('completed = 0');
    }
    if (scope == SearchScope.future) {
      conditions.add('start_date > ?');
      args.add(today);
    }
    if (filters.goal case final goal?) {
      conditions.add('goal_id = ?');
      args.add(goal.id);
    }
    if (filters.priority case final priority?) {
      conditions.add('priority = ?');
      args.add(priority.name);
    }
    const tags = '''
      FROM task_tag_links l JOIN tags g ON g.id = l.tag_id
      WHERE l.task_id = r.id AND r.kind = 'tasks'
    ''';
    if (filters.tag case final tag?) {
      conditions.add('EXISTS (SELECT 1 $tags AND g.name = ?)');
      args.add(tag);
    }
    final key = keyword.trim();
    if (key.isNotEmpty) {
      // instr treats %, _ and quotes literally.
      conditions.add('''(
        instr(lower(title), lower(?)) OR instr(lower(description), lower(?))
        OR instr(lower(goal_name), lower(?))
        OR EXISTS (SELECT 1 $tags AND instr(lower(g.name), lower(?)))
      )''');
      args.addAll(List.filled(4, key));
    }
    if (filters.period case final period?) {
      final start = period.start;
      final end = period.end;
      final column = period.field.column;
      if (column == null) {
        conditions.add('created_at >= ? AND created_at < ?');
        args.addAll([
          DateTime(start.year, start.month, start.day).millisecondsSinceEpoch,
          DateTime(end.year, end.month, end.day + 1).millisecondsSinceEpoch,
        ]);
      } else {
        conditions.add('$column BETWEEN ? AND ?');
        args.addAll([
          DateUtilsHelper.todayString(start),
          DateUtilsHelper.todayString(end),
        ]);
      }
    }
    final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
    final rows = await db.rawQuery(
      '''
      SELECT r.*, (SELECT group_concat(g.name, '、') $tags) tags FROM (
        SELECT * FROM (${sources.join(' UNION ALL ')}) r
        $where ORDER BY created_at DESC, kind, id LIMIT ? OFFSET ?
      ) r ORDER BY created_at DESC, kind, id
    ''',
      [...args, limit, offset],
    );
    return rows.map(SearchHit.fromRow).toList();
  }
}
