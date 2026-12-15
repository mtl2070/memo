import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../database/database_helper.dart';
import '../utils/date_utils.dart';
import 'focus_session.dart';

class FocusStore {
  FocusStore(this._helper);
  final DatabaseHelper _helper;
  static const legacyKey = 'focus_session_v1';

  Future<void> initialize() async {
    final db = await _helper.database;
    if ((await db.query('focus_state', columns: ['id'])).isNotEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(legacyKey);
    final session = legacy == null
        ? FocusSession.initial
        : FocusSession.decode(legacy);
    await db.transaction((txn) async {
      if ((await txn.query('focus_state')).isNotEmpty) return;
      // 旧版仅有最后一天的轮数和总轮数，不能由当前设置反推过去的分钟数。
      Future<void> migrate(String id, String? day, int count) async {
        if (count == 0) return;
        await txn.insert('focus_history', {
          'id': id,
          'day': day,
          'rounds': count,
          'is_habit': 0,
          'interrupted': 0,
        });
      }

      await migrate('legacy-total', null, session.completed - session.dayCount);
      await migrate('legacy-day', session.completedDay, session.dayCount);
      await txn.insert('focus_state', {'id': 1, 'payload': session.encode()});
    });
    if (legacy != null) await prefs.remove(legacyKey);
  }

  Future<FocusSession> load(DateTime now) async {
    await initialize();
    final db = await _helper.database;
    return db.transaction((txn) async {
      final before = await _read(txn);
      var next = before.settle(now).refreshDay(now);
      if (next.isReady && next.completedDay == null && next.completed > 0) {
        next = await _reconcileDay(txn, next, now);
      }
      return _persist(txn, before, next, now);
    });
  }

  Future<FocusSession> _read(DatabaseExecutor db) async {
    final row = (await db.query('focus_state', where: 'id = 1')).single;
    return FocusSession.decode(row['payload']! as String);
  }

  // 调整系统日期或跨时区回到之前的一天时，以已保存的明细为准。
  Future<FocusSession> _reconcileDay(
    DatabaseExecutor db,
    FocusSession session,
    DateTime now,
  ) async {
    final day = DateUtilsHelper.todayString(now);
    final count = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COALESCE(SUM(rounds), 0) FROM focus_history WHERE day = ?',
        [day],
      ),
    )!;
    return count == session.completedOn(now)
        ? session
        : session.withDailyTotal(day, count);
  }

  Future<FocusSession> save(
    FocusSession before,
    FocusSession next,
    DateTime now,
  ) async {
    final db = await _helper.database;
    return db.transaction((txn) async {
      final current = await _read(txn);
      // 恢复备份或另一个窗口已先完成此轮，不让旧页面覆盖较新的状态。
      if (current.encode() != before.encode()) return current;
      return _persist(txn, before, next.refreshDay(now), now);
    });
  }

  Future<FocusSession> _persist(
    Transaction txn,
    FocusSession before,
    FocusSession next,
    DateTime now,
  ) async {
    if (identical(before, next)) return next;
    final finished = next.completed == before.completed + 1;
    final interrupted =
        !before.isBreak && !before.isReady && next.isReady && !finished;
    if (finished || interrupted) {
      final end = finished ? before.deadline! : now;
      final subject = before.subject;
      await txn.insert('focus_history', {
        'id': const Uuid().v4(),
        'day': DateUtilsHelper.todayString(end),
        'ended_at': end.millisecondsSinceEpoch,
        'minutes': finished
            ? before.plan.minutes
            : (before.duration - before.remaining(now)).inMinutes,
        'rounds': finished ? 1 : 0,
        'subject_id': subject?.id,
        'subject_title': subject?.title,
        'goal_name': subject?.goalName,
        'is_habit': subject?.isHabit == true ? 1 : 0,
        'interrupted': interrupted ? 1 : 0,
      });
      if (finished && next.completedDay != before.completedDay) {
        next = await _reconcileDay(txn, next, now);
      }
    }
    await txn.update('focus_state', {
      'payload': next.encode(),
    }, where: 'id = 1');
    return next;
  }

  Future<List<Map<String, Object?>>> days() async {
    final db = await _helper.database;
    return db.rawQuery('''
      SELECT day, SUM(rounds) AS rounds, SUM(interrupted) AS stops,
        SUM(CASE WHEN interrupted=0 THEN minutes ELSE 0 END) AS minutes,
        SUM(CASE WHEN minutes IS NULL THEN rounds ELSE 0 END) AS unknown
      FROM focus_history GROUP BY day ORDER BY day DESC
    ''');
  }

  Future<List<Map<String, Object?>>> records(String day) async {
    final db = await _helper.database;
    return db.query(
      'focus_history',
      where: 'day = ?',
      whereArgs: [day],
      orderBy: 'ended_at DESC',
    );
  }
}

void validateFocusBackup(
  List<Map<String, Object?>> history,
  List<Map<String, Object?>> states,
) {
  const fields = {
    'id',
    'day',
    'ended_at',
    'minutes',
    'rounds',
    'subject_id',
    'subject_title',
    'goal_name',
    'is_habit',
    'interrupted',
  };
  final ids = <String>{};
  const error = FormatException('备份中的专注记录无效');
  if (states.length != 1) throw error;
  final state = states.single;
  if (state.length != 2 ||
      state['id'] is! int ||
      state['id'] != 1 ||
      state['payload'] is! String) {
    throw error;
  }
  final FocusSession session;
  try {
    session = FocusSession.decode(state['payload'] as String);
  } catch (_) {
    throw error;
  }
  var rounds = 0;
  var dayRounds = 0;
  for (final row in history) {
    final id = row['id'];
    final day = row['day'];
    final time = row['ended_at'];
    final minutes = row['minutes'];
    final count = row['rounds'];
    final stop = row['interrupted'];
    if (row.keys.any((key) => !fields.contains(key)) ||
        id is! String ||
        id.isEmpty ||
        !ids.add(id) ||
        (day != null && (day is! String || !isFocusDay(day))) ||
        (time != null && (time is! int || time.abs() > 8640000000000000)) ||
        count is! int ||
        count < 0 ||
        (stop != 1 && stop != 0) ||
        stop is! int ||
        (row['is_habit'] != 1 && row['is_habit'] != 0) ||
        row['is_habit'] is! int ||
        [
          'subject_id',
          'subject_title',
          'goal_name',
        ].any((k) => row[k] != null && row[k] is! String) ||
        (minutes == null
            ? (time != null || stop != 0 || count < 1)
            : (minutes is! int ||
                  minutes < 1 - stop ||
                  minutes > FocusSession.maxMinutes ||
                  day == null ||
                  time == null ||
                  count != 1 - stop))) {
      throw error;
    }
    rounds += count;
    if (session.completedDay != null && day == session.completedDay) {
      dayRounds += count;
    }
  }
  if (rounds != session.completed || dayRounds != session.dayCount) {
    throw error;
  }
}
