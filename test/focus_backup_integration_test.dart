import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/screens/focus/focus_screen.dart';
import 'package:memo_app/services/backup_service.dart';
import 'package:memo_app/services/focus_session.dart';
import 'package:memo_app/services/focus_store.dart';
import 'package:memo_app/services/notification_service.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Alarms extends Fake implements NotificationService {
  // 与通知服务的串行队列一致，记录请求的入队顺序，null 表示撤销。
  final requests = <DateTime?>[];
  Completer<void>? cancelling;

  @override
  Future<bool> hasRequestedPermission() async => true;

  @override
  Future<void> cancelFocusEnd() async {
    requests.add(null);
    await cancelling?.future;
  }

  @override
  Future<void> scheduleFocusEnd(DateTime end, {required bool isBreak}) async {
    requests.add(end);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const plan = (minutes: 12, rounds: 2, shortBreak: 3, longBreak: 17);
  const subject = FocusSubject('reading', true, '阅读', '学习', sameNameIndex: 2);
  late Directory temp;
  late File file;
  late DatabaseHelper helper;
  late FocusStore store;
  late BackupService backup;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  Future<void> open() async {
    helper = DatabaseHelper.forTesting(path.join(temp.path, 'memo.db'));
    await helper.database;
    store = FocusStore(helper);
    backup = BackupService(helper);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('memo_focus_backup_');
    file = File(path.join(temp.path, 'backup.json'));
    await open();
  });

  tearDown(() async {
    await helper.close();
    await temp.delete(recursive: true);
  });

  Future<void> reopen() async {
    await helper.close();
    await open();
  }

  Future<ProviderContainer> mountFocus(
    WidgetTester tester,
    _Alarms alarms,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(helper),
          notificationServiceProvider.overrideWithValue(alarms),
        ],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(FocusScreen)));
  }

  test('首次升级时并发统计和导出只迁移一次，过期计时等专注页读取时才结算', () async {
    final end = DateTime(2025, 3, 6, 0, 10);
    SharedPreferences.setMockInitialValues({
      'focus_session_v1': jsonEncode({
        'isBreak': false,
        'completed': 7,
        'dayCount': 2,
        'completedDay': '2025-03-05',
        'deadline': end.millisecondsSinceEpoch,
        'subject': subject.toJson(),
      }),
    });
    final (counts, bytes) = await (
      backup.currentCounts(),
      backup.exportBytes(),
    ).wait;
    expect(counts['focusHistory'], 2);
    expect(
      (await SharedPreferences.getInstance()).containsKey('focus_session_v1'),
      isFalse,
    );
    await file.writeAsBytes(bytes);
    final preview = await backup.previewFile(file);
    expect(preview.count('focusHistory'), 2);
    expect(await store.records('2025-03-06'), isEmpty);
    await backup.restore(preview);
    await reopen();
    expect((await backup.previewRecovery())!.count('focusHistory'), 2);
    final legacy = await store.days();
    expect(legacy.map((row) => row['day']), ['2025-03-05', null]);
    expect(legacy.map((row) => row['unknown']), [2, 5]);
    expect(legacy.map((row) => row['minutes']), everyElement(isNull));
    final old = (await store.records('2025-03-05')).single;
    expect(old['ended_at'], isNull);
    expect(old['subject_id'], isNull);

    final later = DateTime(2025, 3, 9);
    final idle = await store.load(later);
    expect(idle.completed, 8);
    expect(idle.round, 1);
    expect(idle.isReady, isTrue);
    expect(idle.completedOn(later), 0);
    final record = (await store.records('2025-03-06')).single;
    expect(record['ended_at'], end.millisecondsSinceEpoch);
    expect(record['subject_title'], '阅读');
    expect(record['minutes'], 25);
    await reopen();
    expect((await store.load(later)).completed, 8);
    expect((await store.days()).map((row) => row['rounds']), [1, 2, 5]);
  });

  test('跨年运行中导出，暂停后导入拒绝旧页面写入，回退恢复暂停进度和自定义休息', () async {
    final first = DateTime(2025, 12, 31, 23, 38);
    final initial = await store.load(first);
    final running = initial.configure(plan).start(first);
    await store.save(initial, running, first);
    final rest = await store.load(running.deadline!);
    expect(rest.duration, const Duration(minutes: 3));
    final short = await store.save(
      rest,
      rest.start(running.deadline!),
      running.deadline!,
    );
    final second = DateTime(2025, 12, 31, 23, 53);
    final ready = await store.load(second);
    expect(short.deadline, second);
    expect(ready.round, 2);
    final active = await store.save(
      ready,
      ready.select(subject).start(second),
      second,
    );
    await file.writeAsBytes(await backup.exportBytes());
    final preview = await backup.previewFile(file);
    final pause = DateTime(2026, 1, 1, 0, 1);
    final paused = await store.save(active, active.pause(pause), pause);
    await backup.restore(preview);
    final stale = await store.save(paused, paused.endEarly(), pause);
    expect(stale.deadline, DateTime(2026, 1, 1, 0, 5));
    expect(await store.records('2026-01-01'), isEmpty);
    await reopen();
    final restored = await store.load(pause);
    expect(restored.subject!.toJson(), subject.toJson());
    expect(restored.round, 2);
    expect(restored.completedOn(pause), 0);
    final end = restored.deadline!;
    final results = await Future.wait([
      store.save(restored, restored.settle(end), end),
      FocusStore(helper).load(end),
      store.load(end),
    ]);
    for (final session in results) {
      expect(session.completed, 2);
      expect(session.completedOn(end), 1);
      expect(session.phaseName, '长休息');
      expect(session.duration, const Duration(minutes: 17));
    }
    final record = (await store.records('2026-01-01')).single;
    expect(record['ended_at'], end.millisecondsSinceEpoch);
    expect(record['is_habit'], 1);
    expect(record['goal_name'], '学习');
    expect(record['minutes'], 12);

    await backup.restore((await backup.previewRecovery())!);
    await reopen();
    final nextDay = DateTime(2026, 1, 2, 8);
    final recovered = await store.load(nextDay);
    expect(recovered.round, 2);
    expect(recovered.pausedTime, const Duration(minutes: 4));
    expect(recovered.subject!.toJson(), subject.toJson());
    expect(recovered.plan, plan);
    expect((await store.days()).single['day'], '2025-12-31');
    await store.save(recovered, recovered.start(nextDay), nextDay);
    final finished = await store.load(DateTime(2026, 1, 2, 8, 4));
    expect(finished.phaseName, '长休息');
    expect((await store.records('2026-01-02')).single['minutes'], 12);
    expect((await store.load(DateTime(2026, 1, 3))).round, 1);
  });

  test('旧版备份不覆盖暂停中的短休息，跨天继续和到时均不追加专注记录', () async {
    final start = DateTime(2025, 4, 10, 23, 46);
    final initial = await store.load(start);
    final focus = initial.configure(plan).start(start);
    await store.save(initial, focus, start);
    final rest = await store.load(focus.deadline!);
    final running = await store.save(
      rest,
      rest.start(focus.deadline!),
      focus.deadline!,
    );
    final pause = DateTime(2025, 4, 10, 23, 59);
    await store.save(running, running.pause(pause), pause);
    final old = await backup.exportAll()
      ..['version'] = '2.2'
      ..remove('preferences')
      ..remove('focusHistory')
      ..remove('focusState');
    await backup.importFromMap(old);
    await reopen();
    final midnight = DateTime(2025, 4, 11);
    final paused = await store.load(midnight);
    expect(paused.phaseName, '短休息');
    expect(paused.pausedTime, const Duration(minutes: 2));
    await store.save(paused, paused.start(midnight), midnight);
    await reopen();
    final ready = await store.load(DateTime(2025, 4, 11, 0, 2));
    expect(ready.isReady, isTrue);
    expect(ready.isBreak, isFalse);
    expect(ready.plan, plan);
    expect(ready.completed, 1);
    expect((await store.days()).single['day'], '2025-04-10');
    expect((await store.records('2025-04-10')).single['rounds'], 1);
  });

  test('跨天暂停后提前结束，备份往返只记录实际用时和中断日，不计入已完成时长', () async {
    final start = DateTime(2025, 5, 1, 23, 53);
    final initial = await store.load(start);
    final active = initial.select(subject).configure(plan).start(start);
    await store.save(initial, active, start);
    final pause = DateTime(2025, 5, 1, 23, 58, 40);
    await store.save(active, active.pause(pause), pause);
    await reopen();
    final stop = DateTime(2025, 5, 3, 9);
    final paused = await store.load(stop);
    await store.save(paused, paused.endEarly(), stop);
    await store.save(paused, paused.endEarly(), stop);
    await file.writeAsBytes(await backup.exportBytes());
    await backup.importFromFile(file);
    final record = (await store.records('2025-05-03')).single;
    expect(record['subject_id'], 'reading');
    expect(record['minutes'], 5);
    expect(record['ended_at'], stop.millisecondsSinceEpoch);
    final day = (await store.days()).single;
    expect(day['stops'], 1);
    expect(day['rounds'], 0);
    expect(day['minutes'], 0);
    expect((await store.load(stop)).completed, 0);
  });

  test('历史写入后状态更新失败，整轮回滚，重启补记一次且备份仍能恢复', () async {
    final start = DateTime(2025, 6, 1, 10);
    final initial = await store.load(start);
    final active = await store.save(initial, initial.start(start), start);
    final db = await helper.database;
    await db.execute('''
      CREATE TEMP TRIGGER fail_settlement BEFORE UPDATE ON focus_state
      BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END
    ''');
    final end = active.deadline!;
    await expectLater(store.load(end), throwsA(isA<DatabaseException>()));
    expect(await store.days(), isEmpty);
    await file.writeAsBytes(await backup.exportBytes());
    await reopen();
    expect((await store.load(end)).completed, 1);
    await backup.importFromFile(file);
    expect(await store.days(), isEmpty);
    expect((await store.load(end)).completed, 1);
    expect((await store.records('2025-06-01')).single['minutes'], 25);
  });

  test('导入时拒绝历史轮数和计时状态不符的备份，保留当前计时和上一个副本', () async {
    final start = DateTime(2025, 7, 1, 10);
    final initial = await store.load(start);
    final active = await store.save(initial, initial.start(start), start);
    final running = await backup.exportAll();
    final end = active.deadline!;
    await store.load(end);
    final completed = await backup.exportAll();
    await backup.importFromMap(running);
    final inconsistent = {
      ...running,
      'focusHistory': completed['focusHistory'],
    };
    await expectLater(
      backup.importFromMap(inconsistent),
      throwsA(isA<BackupValidationException>()),
    );
    expect((await store.load(start)).deadline, end);
    expect(await store.days(), isEmpty);
    await backup.restore((await backup.previewRecovery())!);
    expect((await store.records('2025-07-01')).single['minutes'], 25);
    expect((await store.load(end)).completed, 1);
  });

  testWidgets('跨日继续暂停的短休息，手动结束后必须撤销通知', (tester) async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - 1, 12);
    final initial = await store.load(start);
    final active = await store.save(
      initial,
      initial.configure(plan).start(start),
      start,
    );
    final end = active.deadline!;
    final rest = await store.load(end);
    final running = await store.save(rest, rest.start(end), end);
    final pause = end.add(const Duration(minutes: 1));
    await store.save(running, running.pause(pause), pause);
    final alarms = _Alarms();
    await mountFocus(tester, alarms);
    await tester.tap(find.byTooltip('继续休息'));
    await tester.pumpAndSettle();
    expect(alarms.requests.single, isNotNull);
    await tester.tap(find.byTooltip('结束休息'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始专注'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(alarms.requests.last, isNull, reason: '结束休息后仍保留原到时提醒');
  });

  testWidgets('正常导入按运行快照的原截止时间重排提醒，回退到暂停副本时撤销', (tester) async {
    final now = DateTime.now();
    final initial = await store.load(now);
    final active = await store.save(
      initial,
      initial.configure(plan).start(now),
      now,
    );
    final runningBackup = await backup.exportAll();
    await store.save(active, active.pause(now), now);
    final alarms = _Alarms();
    final container = await mountFocus(tester, alarms);
    await backup.importFromMap(runningBackup);
    container.read(restoredDataProvider.notifier).state++;
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停专注'), findsOneWidget);
    expect(
      alarms.requests.last?.millisecondsSinceEpoch,
      active.deadline!.millisecondsSinceEpoch,
    );
    await backup.restore((await backup.previewRecovery())!);
    container.read(restoredDataProvider.notifier).state++;
    await tester.pumpAndSettle();
    expect(find.byTooltip('继续专注'), findsOneWidget);
    expect(alarms.requests.last, isNull);
    expect(await store.days(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final restoreAgain in [false, true]) {
    final action = restoreAgain ? '回退至暂停的副本' : '手动暂停专注';
    testWidgets('导入运行中的计时后立即$action，取消提醒返回后不应再安排旧计时', (tester) async {
      final now = DateTime.now();
      final initial = await store.load(now);
      final active = await store.save(initial, initial.start(now), now);
      final runningBackup = await backup.exportAll();
      await store.save(active, active.pause(now), now);
      final alarms = _Alarms()..cancelling = Completer<void>();
      final container = await mountFocus(tester, alarms);
      await backup.importFromMap(runningBackup);
      container.read(restoredDataProvider.notifier).state++;
      await tester.pumpAndSettle();
      expect(alarms.requests, [null]);
      if (restoreAgain) {
        await backup.restore((await backup.previewRecovery())!);
        container.read(restoredDataProvider.notifier).state++;
      } else {
        await tester.tap(find.byTooltip('暂停专注'));
      }
      await tester.pumpAndSettle();
      alarms.cancelling!.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('继续专注'), findsOneWidget);
      expect((await store.load(DateTime.now())).pausedTime, isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(alarms.requests.last, isNull, reason: '已暂停但仍安排了旧计时');
    });
  }
}
