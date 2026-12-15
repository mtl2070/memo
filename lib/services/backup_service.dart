import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../core/enums.dart';
import '../database/database_helper.dart';
import '../models/day_plan.dart';
import '../utils/date_utils.dart';
import 'backup_preferences.dart';
import 'focus_store.dart';

typedef _BackupRows = Map<String, List<Map<String, Object?>>>;

/// 持有已经校验过的内容，用户确认后不再从外部路径重新读取文件。
class BackupPreview {
  BackupPreview._(this._rows, this._preferences, this.exportedAt, this._source);

  final _BackupRows _rows;
  final BackupPreferences? _preferences;
  final String? _source;
  final DateTime? exportedAt;

  bool get isRecovery => _source != null;
  bool get hasPreferences => _preferences != null;
  int? count(String key) => _rows[key]?.length;
}

class BackupService {
  BackupService(this._db);

  final DatabaseHelper _db;

  static const currentVersion = '3.1';
  static const _supportedVersions = {
    '1.0',
    '2.0',
    '2.1',
    '2.2',
    '3.0',
    currentVersion,
  };
  static const maxBackupBytes = 20 * 1024 * 1024;
  // 按外键依赖顺序插入，反序清空。恢复副本本身不进入备份。
  static const _tables = {
    'goals': 'goals',
    'phases': 'phases',
    'taskTags': 'tags',
    'tasks': 'tasks',
    'taskTagLinks': 'task_tag_links',
    'habitTasks': 'habit_tasks',
    'habitSchedules': 'habit_schedules',
    'habitCompletions': 'habit_completions',
    'unlockedAchievements': 'unlocked_achievements',
    'focusHistory': 'focus_history',
    'focusState': 'focus_state',
    'planTemplates': 'plan_templates',
    'planWeekdays': 'plan_weekdays',
    'planDays': 'plan_days',
  };

  Future<Map<String, dynamic>> _snapshot(
    Transaction txn,
    BackupPreferences preferences, {
    bool forRecovery = false,
  }) async => {
    'version': currentVersion,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'preferences': preferences.values,
    for (final entry in _tables.entries)
      // 仅恢复副本原样保留标签字典，外部文件不带已无任务引用的旧标签。
      entry.key: await txn.query(
        entry.value,
        where: !forRecovery && entry.key == 'taskTags'
            ? 'id IN (SELECT tag_id FROM task_tag_links)'
            : null,
      ),
  };

  Future<Map<String, dynamic>> exportAll() async {
    await FocusStore(_db).initialize();
    final db = await _db.database;
    final prefs = await SharedPreferences.getInstance();
    return db.transaction(
      (txn) => _snapshot(txn, BackupPreferences.capture(prefs)),
    );
  }

  Future<Uint8List> exportBytes() async {
    final data = await exportAll();
    _prepare(data);
    final bytes = utf8.encode(jsonEncode(data));
    if (bytes.length > maxBackupBytes) {
      throw const BackupValidationException('备份文件超过 20 MB 限制');
    }
    return bytes;
  }

  Future<File> exportToFile() async {
    final bytes = await exportBytes();
    final dir = await getApplicationDocumentsDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final file = File('${dir.path}/memo_backup_$timestamp.json');
    return file.writeAsBytes(bytes, flush: true);
  }

  Future<Map<String, int>> currentCounts() async {
    await FocusStore(_db).initialize();
    final db = await _db.database;
    return db.transaction(
      (txn) async => {
        for (final key in [
          'goals',
          'tasks',
          'habitTasks',
          'habitCompletions',
          'focusHistory',
          'planTemplates',
          'planDays',
        ])
          key:
              Sqflite.firstIntValue(
                await txn.rawQuery('SELECT COUNT(*) FROM ${_tables[key]}'),
              ) ??
              0,
      },
    );
  }

  Future<BackupPreview> previewFile(File file) async {
    if (await file.length() > maxBackupBytes) {
      throw const BackupValidationException('备份文件超过 20 MB 限制');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > maxBackupBytes) {
      throw const BackupValidationException('备份文件超过 20 MB 限制');
    }
    return _decode(utf8.decode(bytes));
  }

  BackupPreview _decode(String text, {bool recovery = false}) {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const BackupValidationException('备份顶层必须是 JSON 对象');
    }
    return _prepare(decoded, source: recovery ? text : null);
  }

  BackupPreview _prepare(Map<String, dynamic> data, {String? source}) {
    final rows = validateAndNormalize(data);
    final date = data['exportedAt'];
    try {
      final preferences =
          data['version'] == currentVersion ||
              data['version'] == '3.0' ||
              data.containsKey('preferences')
          ? BackupPreferences.parse(data['preferences'])
          : null;
      return BackupPreview._(
        rows,
        preferences,
        date is String ? DateTime.tryParse(date)?.toLocal() : null,
        source,
      );
    } on FormatException catch (e) {
      throw BackupValidationException(e.message);
    }
  }

  Future<void> importFromMap(Map<String, dynamic> data) async =>
      restore(_prepare(data));

  Future<void> importFromFile(File file) async =>
      restore(await previewFile(file));

  Future<BackupPreview?> previewRecovery() async {
    final text = await _readRecovery(await _db.database);
    return text == null ? null : _decode(text, recovery: true);
  }

  Future<String?> _readRecovery(DatabaseExecutor db) async {
    final parts = await db.query('backup_recovery', orderBy: 'id');
    if (parts.isEmpty) return null;
    return parts.map((part) => part['snapshot'] as String).join();
  }

  Future<void> _checkRecovery(Transaction txn, BackupPreview preview) async {
    if (preview._source != await _readRecovery(txn)) {
      throw const BackupValidationException('导入前副本已变更，请重新查看');
    }
  }

  Future<void> clearRecovery(BackupPreview preview) async {
    if (!preview.isRecovery) throw ArgumentError('只能删除本机导入前副本');
    final db = await _db.database;
    await db.transaction((txn) async {
      await _checkRecovery(txn, preview);
      await txn.delete('backup_recovery');
    });
  }

  Future<void> _saveRecovery(Transaction txn, Map<String, dynamic> data) async {
    // 只在当前数据自身可以正常恢复时才允许覆盖。
    _prepare(data);
    final text = jsonEncode(data);
    await txn.delete('backup_recovery');
    // 分段保存，避免 Android 的单行读取上限，且不拆开 UTF-16 代理对。
    const chunk = 128 * 1024;
    var offset = 0;
    while (offset < text.length) {
      var end = (offset + chunk).clamp(0, text.length);
      final last = text.codeUnitAt(end - 1);
      if (last >= 0xd800 && last <= 0xdbff) end--;
      await txn.insert('backup_recovery', {
        'snapshot': text.substring(offset, end),
      });
      offset = end;
    }
  }

  Future<void> restore(BackupPreview preview) async {
    await FocusStore(_db).initialize();
    final db = await _db.database;
    final prefs = await SharedPreferences.getInstance();
    BackupPreferences? rollback;
    try {
      await db.transaction((txn) async {
        if (preview.isRecovery) await _checkRecovery(txn, preview);
        final current = BackupPreferences.capture(prefs);
        await _saveRecovery(
          txn,
          await _snapshot(txn, current, forRecovery: true),
        );
        final keys = preview._rows.keys.toList();
        for (final key in keys.reversed) {
          await txn.delete(_tables[key]!);
        }
        for (final key in keys) {
          await _insertRows(txn, _tables[key]!, preview._rows[key]!);
        }
        // SharedPreferences 无法加入 SQLite 事务，最后写入，失败时补偿还原。
        if (preview._preferences != null) {
          rollback = current;
          await preview._preferences.apply(prefs);
        }
      });
    } catch (_) {
      if (rollback != null) {
        try {
          await rollback!.apply(prefs);
        } catch (_) {
          throw const BackupValidationException('数据库未覆盖，请检查提醒与排序设置是否还原');
        }
      }
      rethrow;
    }
  }

  Map<String, List<Map<String, Object?>>> validateAndNormalize(
    Map<String, dynamic> data,
  ) {
    final version = data['version'];
    if (version is! String || !_supportedVersions.contains(version)) {
      throw BackupValidationException('不支持的备份版本: ${version ?? "缺失"}');
    }

    final result = <String, List<Map<String, Object?>>>{};
    final legacy = version != currentVersion && version != '3.0';
    const planKeys = {'planTemplates', 'planWeekdays', 'planDays'};
    final noPlan = version != currentVersion && !planKeys.any(data.containsKey);
    final noFocus =
        legacy &&
        !data.containsKey('focusHistory') &&
        !data.containsKey('focusState');
    for (final key in _tables.keys) {
      if (noPlan && planKeys.contains(key)) continue;
      // 旧版未记录专注状态，导入时保留本机记录。旧排期属于原习惯，不可继续沿用。
      if (noFocus && (key == 'focusHistory' || key == 'focusState')) continue;
      if (legacy &&
          !data.containsKey(key) &&
          (key == 'habitSchedules' || key == 'unlockedAchievements')) {
        result[key] = [];
        continue;
      }
      final collection = data[key];
      if (collection is! List) {
        throw BackupValidationException('备份缺少有效的 $key 集合');
      }
      result[key] = _rows(collection, key);
    }

    _validateGoals(result['goals']!);
    _validatePhases(result['phases']!);
    _validateTasks(result['tasks']!);
    _validateTags(result['taskTags']!);
    _validateTagLinks(result['taskTagLinks']!);
    _validateHabits(result['habitTasks']!);
    _validateSchedules(result['habitSchedules']!);
    _validateCompletions(result['habitCompletions']!);
    _validateAchievements(result['unlockedAchievements']!);
    _validateReferences(result);
    if (!noPlan) _validatePlans(result);
    if (!noFocus) {
      try {
        validateFocusBackup(result['focusHistory']!, result['focusState']!);
      } on FormatException catch (e) {
        throw BackupValidationException(e.message);
      }
    }
    return result;
  }

  void _validatePlans(_BackupRows rows) {
    final names = <String>{};
    final dates = <String>{};
    final weekdays = <int>{};
    try {
      for (final row in rows['planTemplates']!) {
        _validateColumns(row, 'planTemplates', {'name', 'blocks'});
        final name = _requiredString(row, 'name', 'planTemplates');
        if (!names.add(name)) throw const FormatException('模板名称重复');
        PlanBlock.decode(
          _requiredString(row, 'blocks', 'planTemplates'),
          template: true,
        );
      }
      for (final row in rows['planWeekdays']!) {
        _validateColumns(row, 'planWeekdays', {'weekday', 'template'});
        final day = _requiredInt(row, 'weekday', 'planWeekdays');
        if (day < 1 ||
            day > 7 ||
            !weekdays.add(day) ||
            !names.contains(row['template'])) {
          throw const FormatException('星期与模板的对应关系无效');
        }
      }
      for (final row in rows['planDays']!) {
        _validateColumns(row, 'planDays', {'day', 'blocks'});
        final date = _requiredString(row, 'day', 'planDays');
        _validateDateValue(date, 'planDays.day');
        if (!dates.add(date)) throw const FormatException('规划日期重复');
        PlanBlock.decode(_requiredString(row, 'blocks', 'planDays'));
      }
    } on FormatException catch (e) {
      throw BackupValidationException('时间规划无效，${e.message}');
    }
  }

  List<Map<String, Object?>> _rows(List<dynamic> values, String collection) {
    return values.indexed.map((entry) {
      final (index, value) = entry;
      if (value is! Map) {
        throw BackupValidationException('$collection[$index] 必须是对象');
      }
      return Map<String, Object?>.from(value);
    }).toList();
  }

  void _validateGoals(List<Map<String, Object?>> rows) {
    _validateUniqueIds(rows, 'goals');
    for (final row in rows) {
      _validateColumns(row, 'goals', {
        'id',
        'name',
        'description',
        'difficulty',
        'status',
        'start_date',
        'target_date',
        'created_at',
        'deleted_at',
      });
      _requiredString(row, 'name', 'goals');
      _requiredString(row, 'description', 'goals', allowEmpty: true);
      _enumValue(
        row,
        'difficulty',
        GoalDifficulty.values.map((e) => e.name).toSet(),
        'goals',
      );
      _enumValue(
        row,
        'status',
        GoalStatus.values.map((e) => e.name).toSet(),
        'goals',
      );
      _date(row, 'start_date', 'goals');
      _date(row, 'target_date', 'goals');
      _requiredInt(row, 'created_at', 'goals');
      _nullableInt(row, 'deleted_at', 'goals');
    }
  }

  void _validatePhases(List<Map<String, Object?>> rows) {
    _validateUniqueIds(rows, 'phases');
    for (final row in rows) {
      _validateColumns(row, 'phases', {
        'id',
        'goal_id',
        'name',
        'start_date',
        'end_date',
        'completed',
        'sort_order',
      });
      _requiredString(row, 'goal_id', 'phases');
      _requiredString(row, 'name', 'phases');
      _date(row, 'start_date', 'phases');
      _date(row, 'end_date', 'phases');
      _booleanInt(row, 'completed', 'phases');
      _requiredInt(row, 'sort_order', 'phases');
    }
  }

  void _validateTasks(List<Map<String, Object?>> rows) {
    _validateUniqueIds(rows, 'tasks');
    for (final row in rows) {
      _validateColumns(row, 'tasks', {
        'id',
        'title',
        'description',
        'start_date',
        'due_date',
        'priority',
        'completed',
        'goal_id',
        'created_at',
        'updated_at',
        'completed_at',
        'completed_date',
        'deleted_at',
      });
      _requiredString(row, 'title', 'tasks');
      _requiredString(row, 'description', 'tasks', allowEmpty: true);
      _date(row, 'start_date', 'tasks');
      _date(row, 'due_date', 'tasks');
      final start = row['start_date'] as String?;
      final due = row['due_date'] as String?;
      if (start != null && due != null && start.compareTo(due) > 0) {
        throw const BackupValidationException('待办的截止日期不能早于开始日期');
      }
      _enumValue(
        row,
        'priority',
        TaskPriority.values.map((e) => e.name).toSet(),
        'tasks',
      );
      _booleanInt(row, 'completed', 'tasks');
      _nullableString(row, 'goal_id', 'tasks');
      _requiredInt(row, 'created_at', 'tasks');
      _nullableInt(row, 'updated_at', 'tasks');
      _nullableInt(row, 'completed_at', 'tasks');
      _date(row, 'completed_date', 'tasks');
      final completedAt = row['completed_at'];
      if (row['completed'] == 1 &&
          row['completed_date'] == null &&
          completedAt is int) {
        // 早期备份只有时间戳。与旧数据库升级一致，按导入设备的本地日补一次。
        row['completed_date'] = DateUtilsHelper.todayString(
          DateTime.fromMillisecondsSinceEpoch(completedAt),
        );
      }
      _nullableInt(row, 'deleted_at', 'tasks');
    }
  }

  void _validateTags(List<Map<String, Object?>> rows) {
    _validateUniqueIds(rows, 'taskTags');
    final names = <String>{};
    for (final row in rows) {
      _validateColumns(row, 'taskTags', {'id', 'name'});
      final name = _requiredString(row, 'name', 'taskTags');
      if (!names.add(name)) {
        throw BackupValidationException('taskTags 中存在重复名称: $name');
      }
    }
  }

  void _validateTagLinks(List<Map<String, Object?>> rows) {
    final links = <String>{};
    for (final row in rows) {
      _validateColumns(row, 'taskTagLinks', {'task_id', 'tag_id'});
      final taskId = _requiredString(row, 'task_id', 'taskTagLinks');
      final tagId = _requiredString(row, 'tag_id', 'taskTagLinks');
      if (!links.add('$taskId\u0000$tagId')) {
        throw const BackupValidationException('taskTagLinks 中存在重复关联');
      }
    }
  }

  void _validateHabits(List<Map<String, Object?>> rows) {
    _validateUniqueIds(rows, 'habitTasks');
    for (final row in rows) {
      _validateColumns(row, 'habitTasks', {
        'id',
        'goal_id',
        'title',
        'type',
        'frequency',
        'weekdays',
        'created_at',
        'deleted_at',
        'deleted_by_goal',
        'paused',
      });
      _requiredString(row, 'goal_id', 'habitTasks');
      _requiredString(row, 'title', 'habitTasks');
      _enumValue(
        row,
        'type',
        HabitType.values.map((e) => e.name).toSet(),
        'habitTasks',
      );
      final frequency = _requiredInt(row, 'frequency', 'habitTasks');
      if (frequency < 1) {
        throw const BackupValidationException('习惯频次必须大于 0');
      }
      _validateWeekdays(row, 'habitTasks');
      row.putIfAbsent('paused', () => 0);
      _booleanInt(row, 'paused', 'habitTasks');
      _requiredInt(row, 'created_at', 'habitTasks');
      _nullableInt(row, 'deleted_at', 'habitTasks');
      final deletedByGoal = row['deleted_by_goal'] ?? 0;
      if (deletedByGoal is! int || (deletedByGoal != 0 && deletedByGoal != 1)) {
        throw const BackupValidationException('deleted_by_goal 必须是 0 或 1');
      }
      row['deleted_by_goal'] = deletedByGoal;
    }
  }

  void _validateWeekdays(Map<String, Object?> row, String collection) {
    final weekdays = _requiredString(row, 'weekdays', collection);
    final parsed = weekdays.split(',').map(int.tryParse).toList();
    if (parsed.isEmpty ||
        parsed.any((day) => day == null || day < 1 || day > 7) ||
        parsed.toSet().length != parsed.length) {
      throw BackupValidationException('无效的习惯星期配置: $weekdays');
    }
  }

  void _validateSchedules(List<Map<String, Object?>> rows) {
    final keys = <(String, String)>{};
    for (final row in rows) {
      const name = 'habitSchedules';
      _validateColumns(row, name, {
        'habit_id',
        'effective_date',
        'weekdays',
        'paused',
      });
      final id = _requiredString(row, 'habit_id', name);
      final date = _requiredString(row, 'effective_date', name);
      _validateDateValue(date, 'habitSchedules.effective_date');
      _validateWeekdays(row, name);
      _booleanInt(row, 'paused', name);
      if (!keys.add((id, date))) {
        throw const BackupValidationException('同一习惯在同一天有多条排期');
      }
    }
  }

  void _validateCompletions(List<Map<String, Object?>> rows) {
    _validateUniqueIds(rows, 'habitCompletions');
    final uniqueDates = <String>{};
    for (final row in rows) {
      _validateColumns(row, 'habitCompletions', {
        'id',
        'habit_id',
        'date',
        'count',
      });
      final habitId = _requiredString(row, 'habit_id', 'habitCompletions');
      final date = _requiredString(row, 'date', 'habitCompletions');
      _validateDateValue(date, 'habitCompletions.date');
      final count = _requiredInt(row, 'count', 'habitCompletions');
      if (count < 1) {
        throw const BackupValidationException('打卡次数必须大于 0');
      }
      if (!uniqueDates.add('$habitId\u0000$date')) {
        throw const BackupValidationException('同一习惯同一天存在重复打卡');
      }
    }
  }

  void _validateAchievements(List<Map<String, Object?>> rows) {
    _validateUniqueIds(rows, 'unlockedAchievements');
    for (final row in rows) {
      _validateColumns(row, 'unlockedAchievements', {'id', 'unlocked_at'});
      _requiredInt(row, 'unlocked_at', 'unlockedAchievements');
    }
  }

  void _validateReferences(Map<String, List<Map<String, Object?>>> data) {
    final goalIds = _ids(data['goals']!);
    final goalsById = {
      for (final goal in data['goals']!) goal['id']! as String: goal,
    };
    final taskIds = _ids(data['tasks']!);
    final tagIds = _ids(data['taskTags']!);
    final habitIds = _ids(data['habitTasks']!);

    for (final phase in data['phases']!) {
      _requireReference(phase['goal_id'], goalIds, '阶段引用了不存在的目标');
    }
    for (final task in data['tasks']!) {
      final goalId = task['goal_id'];
      if (goalId != null) {
        _requireReference(goalId, goalIds, '待办引用了不存在的目标');
      }
    }
    for (final link in data['taskTagLinks']!) {
      _requireReference(link['task_id'], taskIds, '标签关联引用了不存在的待办');
      _requireReference(link['tag_id'], tagIds, '标签关联引用了不存在的标签');
    }
    for (final habit in data['habitTasks']!) {
      _requireReference(habit['goal_id'], goalIds, '习惯引用了不存在的目标');
      final deletedByGoal = habit['deleted_by_goal'] == 1;
      if (deletedByGoal) {
        final goal = goalsById[habit['goal_id']]!;
        if (habit['deleted_at'] == null || goal['deleted_at'] == null) {
          throw const BackupValidationException('级联删除的习惯必须与已删除目标保持一致');
        }
      }
    }
    for (final schedule in data['habitSchedules']!) {
      _requireReference(schedule['habit_id'], habitIds, '排期引用了不存在的习惯');
    }
    for (final completion in data['habitCompletions']!) {
      _requireReference(completion['habit_id'], habitIds, '打卡记录引用了不存在的习惯');
    }
  }

  Set<String> _ids(List<Map<String, Object?>> rows) =>
      rows.map((row) => row['id']! as String).toSet();

  void _requireReference(Object? value, Set<String> ids, String message) {
    if (value is! String || !ids.contains(value)) {
      throw BackupValidationException('$message: $value');
    }
  }

  void _validateUniqueIds(List<Map<String, Object?>> rows, String collection) {
    final ids = <String>{};
    for (final row in rows) {
      final id = _requiredString(row, 'id', collection);
      if (!ids.add(id)) {
        throw BackupValidationException('$collection 中存在重复 ID: $id');
      }
    }
  }

  void _validateColumns(
    Map<String, Object?> row,
    String collection,
    Set<String> allowed,
  ) {
    final unexpected = row.keys.where((key) => !allowed.contains(key));
    if (unexpected.isNotEmpty) {
      throw BackupValidationException(
        '$collection 包含未知字段: ${unexpected.join(", ")}',
      );
    }
  }

  String _requiredString(
    Map<String, Object?> row,
    String key,
    String collection, {
    bool allowEmpty = false,
  }) {
    final value = row[key];
    if (value is! String || (!allowEmpty && value.trim().isEmpty)) {
      throw BackupValidationException('$collection.$key 必须是有效字符串');
    }
    return value;
  }

  void _nullableString(
    Map<String, Object?> row,
    String key,
    String collection,
  ) {
    final value = row[key];
    if (value != null && value is! String) {
      throw BackupValidationException('$collection.$key 必须是字符串或 null');
    }
  }

  int _requiredInt(Map<String, Object?> row, String key, String collection) {
    final value = row[key];
    if (value is! int) {
      throw BackupValidationException('$collection.$key 必须是整数');
    }
    if (key.endsWith('_at') &&
        (value < -62135596800000 || value > 253402300799999)) {
      throw BackupValidationException('$collection.$key 时间超出有效范围');
    }
    return value;
  }

  void _nullableInt(Map<String, Object?> row, String key, String collection) {
    if (row[key] != null) _requiredInt(row, key, collection);
  }

  void _booleanInt(Map<String, Object?> row, String key, String collection) {
    final value = _requiredInt(row, key, collection);
    if (value != 0 && value != 1) {
      throw BackupValidationException('$collection.$key 必须是 0 或 1');
    }
  }

  void _enumValue(
    Map<String, Object?> row,
    String key,
    Set<String> values,
    String collection,
  ) {
    final value = _requiredString(row, key, collection);
    if (!values.contains(value)) {
      throw BackupValidationException('$collection.$key 枚举值无效: $value');
    }
  }

  void _date(Map<String, Object?> row, String key, String collection) {
    final value = row[key];
    if (value == null) return;
    if (value is! String) {
      throw BackupValidationException('$collection.$key 必须是日期或 null');
    }
    _validateDateValue(value, '$collection.$key');
  }

  void _validateDateValue(String value, String field) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (match == null) {
      throw BackupValidationException('$field 日期格式必须为 yyyy-MM-dd');
    }
    final parsed = DateTime.tryParse('${value}T00:00:00Z');
    if (parsed == null ||
        parsed.year != int.parse(match.group(1)!) ||
        parsed.month != int.parse(match.group(2)!) ||
        parsed.day != int.parse(match.group(3)!)) {
      throw BackupValidationException('$field 包含无效日期: $value');
    }
  }

  Future<void> _insertRows(
    Transaction txn,
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    for (var i = 0; i < rows.length; i += 250) {
      final batch = txn.batch();
      for (final row in rows.skip(i).take(250)) {
        batch.insert(table, row);
      }
      await batch.commit(noResult: true);
    }
  }
}

class BackupValidationException implements Exception {
  const BackupValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}
