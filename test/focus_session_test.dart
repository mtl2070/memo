import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/services/focus_session.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/services/focus_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseHelper database;
  late FocusStore store;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    database = DatabaseHelper.forTesting(inMemoryDatabasePath);
    await database.database;
    store = FocusStore(database);
  });
  tearDown(() => database.close());

  test('锁屏、暂停和进程重建保留同一轮，到期只结算一次', () async {
    final start = DateTime(2026, 11, 22, 22, 50);
    final session = FocusSession.initial
        .select(const FocusSubject('task1', false, '写报告', '课程'))
        .start(start);
    await store.save(await store.load(start), session, start);
    final beforePause = start.add(const Duration(minutes: 10));
    final running = await store.load(beforePause);
    expect(running.remaining(beforePause), const Duration(minutes: 15));
    expect(running.subject?.id, 'task1');
    await store.save(running, running.pause(beforePause), beforePause);
    final resume = DateTime(2026, 11, 22, 23, 40);
    final paused = await store.load(resume);
    expect(paused.deadline, isNull);
    expect(paused.remaining(resume), const Duration(minutes: 15));
    await store.save(paused, paused.start(resume), resume);
    final tomorrow = DateTime(2026, 11, 23, 8);
    final finished = await store.load(tomorrow);
    expect(finished.isBreak, isFalse);
    expect(finished.round, 1);
    expect(finished.isReady, isTrue);
    expect((await store.records('2026-11-22')).single['minutes'], 25);
    expect((await store.days()).single['rounds'], 1);
    expect(finished.completedOn(tomorrow), 0);
    expect((await store.load(tomorrow)).completed, 1);
  });

  test('第四轮进入长休息，提前结束专注不计轮数', () async {
    var now = DateTime(2026, 11, 22, 8);
    var session = FocusSession.initial.start(now).endEarly();
    expect(session.completed, 0);
    for (int round = 1; round <= 4; round++) {
      expect(session.round, round);
      session = session.start(now);
      now = session.deadline!;
      session = session.settle(now);
      expect(session.isReady, isTrue);
      expect(session.completed, round);
      expect(session.duration, Duration(minutes: round == 4 ? 15 : 5));
      session = session.start(now);
      now = session.deadline!;
      session = session.settle(now);
      expect(session.isBreak, isFalse);
      expect(session.isReady, isTrue);
    }
    expect(session.round, 1);
    expect(session.completedOn(now), 4);
  });

  test('自定义时长、每组轮数和关联事项随计时保存，组末才进入长休息', () async {
    var now = DateTime(2026, 11, 22, 8);
    const plan = (minutes: 12, rounds: 2, shortBreak: 7, longBreak: 21);
    var session = FocusSession.initial
        .select(const FocusSubject('1', false, '阅读', null))
        .configure(plan);
    expect(session.subject?.id, '1');
    for (var round = 1; round <= plan.rounds; round++) {
      session = session.start(now);
      expect(session.deadline, now.add(const Duration(minutes: 12)));
      await store.save(await store.load(now), session, now);
      session = await store.load(now.add(const Duration(minutes: 2)));
      expect(session.plan, plan);
      expect(session.round, round);
      expect(
        session.configure((minutes: 5, rounds: 1, shortBreak: 3, longBreak: 9)),
        same(session),
      );
      now = session.deadline!;
      session = await store.load(now);
      expect(
        session.duration,
        Duration(minutes: round == plan.rounds ? 21 : 7),
      );
      session = session.endEarly();
    }
    expect(session.round, 1);
    expect(session.completedOn(now), 2);
    session = session
        .configure((minutes: 7, rounds: 1, shortBreak: 3, longBreak: 9))
        .start(now);
    expect(session.settle(session.deadline!).phaseName, '长休息');
  });

  test('旧版暂停的第四轮长休息升级后保留剩余时间和完成轮数', () async {
    final now = DateTime(2026, 11, 22, 14);
    SharedPreferences.setMockInitialValues({
      'focus_session_v1': jsonEncode({
        'isBreak': true,
        'completed': 8,
        'completedDay': '2026-11-22',
        'dayCount': 3,
        'pausedTime': const Duration(minutes: 11).inMilliseconds,
      }),
    });
    final session = await store.load(now);
    expect(session.plan, FocusSession.defaultPlan);
    final days = await store.days();
    expect(days.map((d) => d['rounds']), [3, 5]);
    expect(days.last['day'], isNull);
    expect((await store.records('2026-11-22')).single['minutes'], isNull);
    expect(session.round, 4);
    expect(session.phaseName, '长休息');
    expect(session.remaining(now), const Duration(minutes: 11));
    expect(session.endEarly().round, 1);
    expect(session.completedOn(now), 3);
  });

  test('日期调回已记录的一天后继续计数，备份中的当日轮数与明细一致', () async {
    final firstDay = DateTime(2026, 12, 8, 10);
    final secondDay = DateTime(2026, 12, 9, 9);
    for (final day in [firstDay, secondDay]) {
      final ready = await store.load(day);
      final running = ready.start(day);
      await store.save(ready, running, day);
      expect((await store.load(running.deadline!)).dayCount, 1);
    }
    final back = await store.load(firstDay);
    expect(back.completedOn(firstDay), 1);
    final active = back.start(firstDay.add(const Duration(hours: 1)));
    await store.save(back, active, firstDay);
    final completed = await store.load(active.deadline!);
    expect(completed.dayCount, 2);
    expect(completed.completed, 3);
    final db = await database.database;
    validateFocusBackup(
      await db.query('focus_history'),
      await db.query('focus_state'),
    );
  });

  test('跨零点运行、重复载入、提前结束分别记入完成日，昨日可回看', () async {
    final start = DateTime(2026, 12, 8, 22);
    final original = await store.load(start);
    final first = original.start(start);
    await store.save(original, first, start);
    final rest = await store.load(first.deadline!);
    final later = DateTime(2026, 12, 8, 23, 45);
    final running = rest.endEarly().start(later);
    await store.save(rest, running, later);
    final midnight = await store.load(DateTime(2026, 12, 9));
    expect(
      midnight.remaining(DateTime(2026, 12, 9)),
      const Duration(minutes: 10),
    );
    expect(midnight.completedOn(DateTime(2026, 12, 9)), 0);
    final settled = await Future.wait([
      store.load(running.deadline!),
      store.load(running.deadline!),
    ]);
    expect(settled.last.completed, 2);
    final other = settled.last.endEarly().start(running.deadline!);
    await store.save(settled.last, other, running.deadline!);
    await store.save(other, other.endEarly(), DateTime(2026, 12, 9, 0, 15));
    final days = await store.days();
    expect(days.map((d) => d['rounds']), [1, 1]);
    expect(days.map((d) => d['minutes']), [25, 25]);
    expect(days.first['stops'], 1);
    final tomorrow = await store.load(DateTime(2026, 12, 10));
    expect(tomorrow.round, 1);
    expect(tomorrow.completed, 2);
    expect(tomorrow.dayCount, 0);
  });
}
