import 'dart:io';

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import 'windows_database.dart';

class DatabaseHelper {
  DatabaseHelper._() : _overridePath = null;

  /// Creates an isolated database for repository and migration tests.
  DatabaseHelper.forTesting(this._overridePath);

  static final DatabaseHelper instance = DatabaseHelper._();

  final String? _overridePath;
  Database? _db;
  static const _version = 10;

  Future<Database> get database async {
    _db ??= await _init();
    return _db!;
  }

  Future<Database> _init() async {
    final options = OpenDatabaseOptions(
      version: _version,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    final override = _overridePath;
    if (override != null) {
      return databaseFactory.openDatabase(override, options: options);
    }
    final defaultPath = join(await getDatabasesPath(), 'memo_app.db');
    if (Platform.isWindows) {
      return openWindowsDatabase(
        targetPath: windowsDatabasePath(),
        legacyPath: defaultPath,
        factory: databaseFactory,
        options: options,
      );
    }
    return databaseFactory.openDatabase(defaultPath, options: options);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE goals ADD COLUMN deleted_at INTEGER');
      await db.execute('ALTER TABLE tasks ADD COLUMN deleted_at INTEGER');
      await db.execute('ALTER TABLE habit_tasks ADD COLUMN deleted_at INTEGER');
    }
    if (oldVersion < 3) {
      await db.execute(
        'ALTER TABLE habit_tasks ADD COLUMN deleted_by_goal INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 4) {
      await _createAchievementsTable(db);
    }
    if (oldVersion < 5) {
      await db.execute('ALTER TABLE tasks ADD COLUMN completed_date TEXT');
      await db.execute('''
        UPDATE tasks
        SET completed_date = date(completed_at / 1000, 'unixepoch', 'localtime')
        WHERE completed = 1 AND completed_at IS NOT NULL
      ''');
    }
    if (oldVersion < 6) {
      await _createPerformanceIndexes(db);
    }
    if (oldVersion < 7) {
      await db.execute('ALTER TABLE tasks ADD COLUMN start_date TEXT');
    }
    if (oldVersion < 8) {
      await db.execute('ALTER TABLE tasks ADD COLUMN updated_at INTEGER');
    }
    if (oldVersion < 9) await _createHistory(db);
    if (oldVersion < 10) await _createPlanner(db);
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE goals (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        difficulty TEXT NOT NULL DEFAULT 'medium',
        status TEXT NOT NULL DEFAULT 'notStarted',
        start_date TEXT,
        target_date TEXT,
        created_at INTEGER NOT NULL,
        deleted_at INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE phases (
        id TEXT PRIMARY KEY,
        goal_id TEXT NOT NULL,
        name TEXT NOT NULL,
        start_date TEXT,
        end_date TEXT,
        completed INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (goal_id) REFERENCES goals(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE tags (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL UNIQUE
      )
    ''');

    await db.execute('''
      CREATE TABLE tasks (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        start_date TEXT,
        due_date TEXT,
        priority TEXT NOT NULL DEFAULT 'medium',
        completed INTEGER NOT NULL DEFAULT 0,
        goal_id TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER,
        completed_at INTEGER,
        completed_date TEXT,
        deleted_at INTEGER,
        FOREIGN KEY (goal_id) REFERENCES goals(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE task_tag_links (
        task_id TEXT NOT NULL,
        tag_id TEXT NOT NULL,
        PRIMARY KEY (task_id, tag_id),
        FOREIGN KEY (task_id) REFERENCES tasks(id) ON DELETE CASCADE,
        FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE habit_tasks (
        id TEXT PRIMARY KEY,
        goal_id TEXT NOT NULL,
        title TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'daily',
        frequency INTEGER NOT NULL DEFAULT 1,
        weekdays TEXT NOT NULL DEFAULT '1,2,3,4,5,6,7',
        created_at INTEGER NOT NULL,
        deleted_at INTEGER,
        deleted_by_goal INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (goal_id) REFERENCES goals(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE habit_completions (
        id TEXT PRIMARY KEY,
        habit_id TEXT NOT NULL,
        date TEXT NOT NULL,
        count INTEGER NOT NULL DEFAULT 1,
        UNIQUE(habit_id, date),
        FOREIGN KEY (habit_id) REFERENCES habit_tasks(id) ON DELETE CASCADE
      )
    ''');

    await _createPerformanceIndexes(db);
    await _createAchievementsTable(db);
    await _createHistory(db);
    await _createPlanner(db);
  }

  Future<void> _createPlanner(Database db) async {
    await db.execute('''
      CREATE TABLE plan_templates (
        name TEXT PRIMARY KEY NOT NULL,
        blocks TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE plan_weekdays (
        weekday INTEGER PRIMARY KEY CHECK(weekday BETWEEN 1 AND 7),
        template TEXT NOT NULL REFERENCES plan_templates(name)
          ON UPDATE CASCADE ON DELETE CASCADE
      )
    ''');
    // 每天独立保存，模板改名、修改、删除均不影响已安排的日期。
    await db.execute('''
      CREATE TABLE plan_days (
        day TEXT PRIMARY KEY NOT NULL,
        blocks TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createHistory(Database db) async {
    await db.execute(
      'ALTER TABLE habit_tasks ADD COLUMN paused INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute('''
      CREATE TABLE habit_schedules (
        habit_id TEXT NOT NULL REFERENCES habit_tasks(id) ON DELETE CASCADE,
        effective_date TEXT NOT NULL,
        weekdays TEXT NOT NULL,
        paused INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(habit_id, effective_date)
      )
    ''');
    // Each finished round owns a snapshot, even if the original task is removed.
    await db.execute('''
      CREATE TABLE focus_history (
        id TEXT PRIMARY KEY,
        day TEXT,
        ended_at INTEGER,
        minutes INTEGER,
        rounds INTEGER NOT NULL,
        subject_id TEXT,
        subject_title TEXT,
        goal_name TEXT,
        is_habit INTEGER NOT NULL,
        interrupted INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_focus_day ON focus_history(day, ended_at)',
    );
    await db.execute(
      'CREATE TABLE focus_state (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE backup_recovery (id INTEGER PRIMARY KEY, snapshot TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE INDEX idx_tasks_completed ON tasks(completed, deleted_at, completed_date, completed_at)',
    );
    await db.execute(
      'CREATE INDEX idx_tasks_start ON tasks(completed, deleted_at, start_date)',
    );
  }

  Future<void> _createPerformanceIndexes(Database db) async {
    if (await _tableExists(db, 'tasks')) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_tasks_due_date ON tasks(due_date)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_tasks_goal_id ON tasks(goal_id)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_tasks_deleted_at ON tasks(deleted_at)',
      );
    }
    if (await _tableExists(db, 'habit_tasks')) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_habits_goal_id ON habit_tasks(goal_id)',
      );
    }
    if (await _tableExists(db, 'habit_completions')) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_habit_completions_date ON habit_completions(date)',
      );
    }
    if (await _tableExists(db, 'phases')) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_phases_goal_id ON phases(goal_id)',
      );
    }
  }

  Future<bool> _tableExists(Database db, String table) async {
    final rows = await db.query(
      'sqlite_master',
      columns: const ['name'],
      where: 'type = ? AND name = ?',
      whereArgs: ['table', table],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> _createAchievementsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS unlocked_achievements (
        id TEXT PRIMARY KEY,
        unlocked_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> close() async {
    final db = _db;
    if (db != null) {
      await db.close();
      _db = null;
    }
  }
}
