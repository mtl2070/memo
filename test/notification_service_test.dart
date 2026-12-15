import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:memo_app/models/models.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/repositories/task_repository.dart';
import 'package:memo_app/screens/settings/settings_screen.dart';
import 'package:memo_app/services/notification_service.dart';

class _ReminderTasks extends Fake implements TaskRepository {
  final items = <Task>[];

  @override
  Future<List<Task>> getAllTasks({bool? completed}) async => items;
}

// Windows 只能列出预约编号，重复使用编号会新增同一时点的提醒。
class _WindowsNotifications extends FlutterLocalNotificationsPlatform
    implements FlutterLocalNotificationsWindows {
  final pending = <int, tz.TZDateTime>{};
  int bookings = 0;

  @override
  Future<bool> initialize(
    WindowsInitializationSettings settings, {
    DidReceiveNotificationResponseCallback? onNotificationReceived,
  }) async => true;

  @override
  Future<List<PendingNotificationRequest>>
  pendingNotificationRequests() async => [
    for (final id in pending.keys)
      PendingNotificationRequest(id, null, null, null),
  ];

  @override
  Future<void> cancel(int id) async => pending.remove(id);

  @override
  Future<void> show(
    int id,
    String? title,
    String? body, {
    String? payload,
    WindowsNotificationDetails? details,
  }) async => fail('不应立即展示提醒');

  @override
  Future<void> zonedSchedule(
    int id,
    String? title,
    String? body,
    tz.TZDateTime scheduledDate,
    WindowsNotificationDetails? details, {
    String? payload,
  }) async {
    expect(pending, isNot(contains(id)));
    pending[id] = scheduledDate;
    bookings++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Task task({required String title, String? dueDate}) {
    return Task(id: title, title: title, dueDate: dueDate, createdAt: 1);
  }

  test('buildDailyReminderBody returns generic message without due tasks', () {
    expect(
      buildDailyReminderBody([
        task(title: '无截止日'),
        task(title: '未来到期', dueDate: '2099-12-31'),
      ], today: '2026-08-11'),
      '请注意今日待办',
    );
  });

  test('buildDailyReminderBody mentions single due task', () {
    expect(
      buildDailyReminderBody([
        task(title: '今天要交', dueDate: '2026-08-11'),
      ], today: '2026-08-11'),
      '「今天要交」待处理',
    );
  });

  test('buildDailyReminderBody summarizes multiple due tasks', () {
    expect(
      buildDailyReminderBody([
        task(title: 'A', dueDate: '2026-08-10'),
        task(title: 'B', dueDate: '2026-08-11'),
      ], today: '2026-08-11'),
      '「A」等 2 项待办待处理',
    );
  });

  testWidgets('settings switch between daily and interval reminders', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final service = NotificationService(_ReminderTasks());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [notificationServiceProvider.overrideWithValue(service)],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('每日及截止提醒时间'), findsOneWidget);
    await tester.tap(find.text('提醒频率'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每 30 分钟'));
    await tester.pumpAndSettle();
    expect(find.text('开始提醒'), findsOneWidget);
    expect(find.text('结束提醒'), findsOneWidget);
    expect(find.text('截止提醒时间'), findsOneWidget);
    expect(
      (await service.getReminderSchedule()).frequency,
      ReminderFrequency.halfHourly,
    );
    expect(await service.isEnabled(), isFalse);
    await tester.tap(find.text('提醒频率'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每天一次'));
    await tester.pumpAndSettle();
    expect(find.text('开始提醒'), findsNothing);
    expect(find.text('每日及截止提醒时间'), findsOneWidget);
  });

  test('Windows 每日提醒滚动续排、改时去重，切换频率和关闭后清理旧预约', () async {
    final windows = _WindowsNotifications();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    FlutterLocalNotificationsPlatform.instance = windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
    });
    SharedPreferences.setMockInitialValues({});
    var now = tz.TZDateTime.utc(2099, 1, 25, 7);
    final service = NotificationService(_ReminderTasks(), clock: () => now);
    windows.pending[1000] = tz.TZDateTime.utc(2099, 1, 25, 8);
    final result = await service.setEnabled(true);
    expect(result.isSuccess, isTrue, reason: result.message);
    expect(windows.pending.values.toSet(), {
      for (var i = 0; i < 30; i++) tz.TZDateTime.utc(2099, 1, 25 + i, 8),
    });
    await service.rescheduleAll();
    expect(windows.bookings, 30);
    now = tz.TZDateTime.utc(2099, 1, 27, 7);
    windows.pending.removeWhere((id, when) => when.isBefore(now));
    await service.rescheduleAll();
    expect(windows.bookings, 32);
    expect(windows.pending, hasLength(30));
    await service.setReminderTime(const ReminderTime(hour: 10, minute: 30));
    expect(windows.pending, hasLength(30));
    expect(
      windows.pending.values.every((d) => d.hour == 10 && d.minute == 30),
      isTrue,
    );
    await service.setReminderSchedule(
      const ReminderSchedule(frequency: ReminderFrequency.hourly),
    );
    expect(windows.pending, isEmpty);
    await service.setReminderSchedule(const ReminderSchedule());
    expect(windows.pending, hasLength(30));
    await service.setEnabled(false);
    expect(windows.pending, isEmpty);
  });

  group('Android reminder scheduling', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    const timezone = MethodChannel('memo/timezone');
    const nativeSettings = MethodChannel('memo/notifications');
    Map<dynamic, dynamic>? interval;
    final pending = <int, Map<dynamic, dynamic>>{};
    final calls = <MethodCall>[];
    late NotificationService service;
    late _ReminderTasks tasks;
    late tz.TZDateTime now;
    late bool exactAllowed;
    late bool notificationsAllowed;
    final mutedChannels = <String>{};
    late bool countdownShowFails;
    late int androidSdkVersion;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferences.setMockInitialValues({});
      tasks = _ReminderTasks();
      now = tz.TZDateTime.utc(2099, 1, 10, 7, 59);
      service = NotificationService(tasks, clock: () => now);
      pending.clear();
      calls.clear();
      exactAllowed = false;
      notificationsAllowed = true;
      mutedChannels.clear();
      countdownShowFails = false;
      androidSdkVersion = 35;
      interval = null;
      messenger.setMockMethodCallHandler(nativeSettings, (call) async {
        if (call.method == 'getAndroidSdkVersion') {
          return androidSdkVersion;
        }
        if (call.method == 'showLiveFocusCountdown') {
          calls.add(call);
        }
        if (call.method == 'setTaskInterval') {
          interval = call.arguments as Map<dynamic, dynamic>?;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(timezone, (_) async => 'UTC');
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'initialize':
            return true;
          case 'requestNotificationsPermission':
          case 'requestPermissions':
          case 'areNotificationsEnabled':
            return notificationsAllowed;
          case 'canScheduleExactNotifications':
            return exactAllowed;
          case 'requestExactAlarmsPermission':
            exactAllowed = true;
            return true;
          case 'getNotificationChannels':
            return [
              for (final id in mutedChannels)
                {
                  'id': id,
                  'name': id,
                  'importance': 0,
                  'showBadge': false,
                  'bypassDnd': false,
                  'playSound': false,
                  'enableLights': false,
                  'enableVibration': false,
                  'ledColor': 0,
                },
            ];
          case 'pendingNotificationRequests':
            return pending.values.toList();
          case 'createNotificationChannel':
            return null;
          case 'zonedSchedule':
            final request = Map<dynamic, dynamic>.from(call.arguments as Map);
            pending[request['id'] as int] = request;
          case 'cancel':
            pending.remove(
              call.arguments is int ? call.arguments : call.arguments['id'],
            );
          case 'cancelAll':
          case 'cancelAllPendingNotifications':
            pending.clear();
          case 'show':
            if (countdownShowFails) {
              throw PlatformException(code: 'show_failed');
            }
            break;
          default:
            fail('unexpected Android method ${call.method}');
        }
        return null;
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(timezone, null);
      messenger.setMockMethodCallHandler(nativeSettings, null);
      debugDefaultTargetPlatformOverride = null;
    });

    test(
      'enabled reminders survive concurrent resume after the due time',
      () async {
        tasks.items.add(task(title: '交申请', dueDate: '2099-01-10'));
        final result = await service.setEnabled(true);
        expect(result.isSuccess, isTrue, reason: result.message);
        expect(result.next, tz.TZDateTime.utc(2099, 1, 10, 8));
        expect(pending.keys, unorderedEquals([1000, 2050]));
        expect(
          pending[1000]!['platformSpecifics']['scheduleMode'],
          'inexactAllowWhileIdle',
        );
        calls.clear();
        now = tz.TZDateTime.utc(2099, 1, 10, 8, 1);
        await Future.wait([service.rescheduleAll(), service.rescheduleAll()]);
        expect(calls.map((c) => c.method), isNot(contains('zonedSchedule')));
        expect(
          calls.map((c) => c.method),
          isNot(contains('requestExactAlarmsPermission')),
        );
        expect(calls.map((c) => c.method), isNot(contains('cancelAll')));
        expect(pending.keys, unorderedEquals([1000, 2050]));
        tasks.items.clear();
        await service.rescheduleAll();
        expect(pending.keys, [1000]);
        await Future.wait([
          service.rescheduleAll(),
          service.setEnabled(false),
          service.rescheduleAll(),
        ]);
        expect(pending, isEmpty);
      },
    );

    test(
      'current minute is shown once, then repeats from the next day',
      () async {
        await service.setEnabled(true);
        now = tz.TZDateTime.utc(2099, 1, 31, 23, 59, 12);
        final result = await service.setReminderTime(
          const ReminderTime(hour: 23, minute: 59),
        );
        expect(result.isSuccess, isTrue, reason: result.message);
        expect(result.next, tz.TZDateTime.utc(2099, 2, 1, 23, 59));
        await service.rescheduleAll();
        expect(calls.where((c) => c.method == 'show'), hasLength(1));
        expect(
          pending[1000]!['matchDateTimeComponents'],
          DateTimeComponents.time.index,
        );
      },
    );

    test('new tasks never reuse a delivered notification ID', () async {
      tasks.items.add(task(title: '已送达', dueDate: '2099-01-10'));
      await service.setEnabled(true);
      pending.remove(2050); // 系统已投递，记录只留在通知栏。
      now = tz.TZDateTime.utc(2099, 1, 10, 9);
      tasks.items.add(task(title: '明天', dueDate: '2099-01-11'));
      await service.rescheduleAll();
      expect(pending.keys, unorderedEquals([1000, 2051]));
      tasks.items.clear();
      calls.clear();
      await service.rescheduleAll();
      expect(
        calls.where((c) => c.method == 'cancel').map((c) => c.arguments['id']),
        [2051],
      );
    });

    test('precise timing is requested only from the explicit action', () async {
      await service.setEnabled(true);
      expect(
        calls.map((c) => c.method),
        isNot(contains('requestExactAlarmsPermission')),
      );
      final result = await service.requestExactReminders();
      expect(result.isSuccess, isTrue, reason: result.message);
      expect(
        pending[1000]!['platformSpecifics']['scheduleMode'],
        'exactAllowWhileIdle',
      );
      notificationsAllowed = false;
      expect((await service.rescheduleAll()).message, contains('允许 Memo 发送通知'));
    });

    test('a muted daily channel keeps separate deadline reminders', () async {
      mutedChannels.add('memo_daily');
      tasks.items.add(task(title: '交申请', dueDate: '2099-01-10'));
      final result = await service.setEnabled(true);
      expect(result.isSuccess, isTrue, reason: result.message);
      expect(result.message, contains('每日提醒'));
      expect(await service.isEnabled(), isTrue);
      expect(pending.keys, unorderedEquals([1000, 2050]));
    });

    test('每日重复通知不携带会过时的标题，独立截止通知保留具体标题', () async {
      tasks.items.add(task(title: '交申请', dueDate: '2099-01-10'));
      await service.setEnabled(true);
      expect(pending[1000]!['body'], '请注意今日待办');
      expect(pending[2050]!['body'], contains('交申请'));
      now = tz.TZDateTime.utc(2099, 1, 10, 9);
      tasks.items.clear();
      await service.rescheduleAll();
      expect(pending.keys, [1000]);
      expect(pending[1000]!['body'], '请注意今日待办');
    });

    test('已过提醒时刻也会迁移旧版动态正文，保留延迟中的独立截止通知', () async {
      tasks.items.add(task(title: '交申请', dueDate: '2099-01-10'));
      await service.setEnabled(true);
      pending[1000]!['body'] = '「已完成事项」待处理';
      now = tz.TZDateTime.utc(2099, 1, 10, 8, 1);
      calls.clear();
      await service.rescheduleAll();
      expect(pending[1000]!['body'], '请注意今日待办');
      expect(pending[2050]!['body'], contains('交申请'));
      expect(calls.where((c) => c.method == 'zonedSchedule'), hasLength(1));
      expect(calls.where((c) => c.method == 'show'), isEmpty);
      expect(calls.where((c) => c.method == 'cancel'), isEmpty);
    });

    test('单独关闭截止频道会在设置检查和预约结果中说明', () async {
      mutedChannels.add('memo_due');
      tasks.items.add(task(title: '申请', dueDate: '2099-01-10'));
      final result = await service.setEnabled(true);
      expect(result.isSuccess, isTrue);
      expect(result.message, contains('截止提醒'));
      expect(await service.deliveryProblem(), contains('截止提醒'));
      expect(pending.keys, unorderedEquals([1000, 2050]));
    });

    testWidgets('超出截止名额时设置页给出提示，名额空出后补排并清除提示', (tester) async {
      // 在组件测试的时钟内创建异步队列。
      debugDefaultTargetPlatformOverride = null;
      SharedPreferences.setMockInitialValues({});
      service = NotificationService(tasks, clock: () => now);
      for (var i = 0; i < 51; i++) {
        tasks.items.add(task(title: '申请 $i', dueDate: '2099-01-11'));
      }
      final result = await service.setEnabled(true);
      expect(result.isSuccess, isTrue);
      expect(result.message, contains('1 项'));
      expect(pending.keys.where((id) => id >= 2000), hasLength(50));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [notificationServiceProvider.overrideWithValue(service)],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('部分截止提醒尚未安排'), findsOneWidget);
      final interval = await service.setReminderSchedule(
        const ReminderSchedule(frequency: ReminderFrequency.hourly),
      );
      expect(interval.message, contains('1 项'));
      tasks.items.removeAt(0);
      expect((await service.rescheduleAll()).message, isNull);
      expect(
        pending.values.any((entry) => entry['body'] == '「申请 50」今日到期'),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.text('部分截止提醒尚未安排'), findsNothing);
    });

    test('upgrade preserves older alarms awaiting delivery', () async {
      SharedPreferences.setMockInitialValues({'notifications_enabled': true});
      tasks.items.add(task(title: '交申请', dueDate: '2099-01-10'));
      pending[1000] = {'id': 1000, 'body': '请注意今日待办', 'payload': ''};
      pending[2000] = {'id': 2000, 'body': '「交申请」今日到期', 'payload': ''};
      now = tz.TZDateTime.utc(2099, 1, 10, 8, 1);
      final result = await service.rescheduleAll();
      expect(result.isSuccess, isTrue, reason: result.message);
      expect(calls.map((c) => c.method), isNot(contains('zonedSchedule')));
      expect(pending.keys, unorderedEquals([1000, 2000]));
      now = tz.TZDateTime.utc(2099, 1, 11, 7);
      await service.rescheduleAll();
      expect(pending[1000]!['payload'], startsWith('daily/8:00/'));
    });

    test(
      'iOS keeps booked deadlines and a focus slot when interval alarms fill the queue',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        IOSFlutterLocalNotificationsPlugin.registerWith();
        for (var i = 0; i < 50; i++) {
          tasks.items.add(task(title: '事项 $i', dueDate: '2099-01-15'));
        }
        await service.setEnabled(true);
        await service.setReminderSchedule(
          const ReminderSchedule(frequency: ReminderFrequency.halfHourly),
        );
        expect(pending.keys.where((id) => id >= 2000), hasLength(50));
        expect(
          pending.keys.where((id) => id >= 1100 && id < 2000),
          hasLength(13),
        );
        calls.clear();
        await service.scheduleFocusEnd(
          now.add(const Duration(minutes: 25)),
          isBreak: false,
        );
        expect(calls.map((call) => call.method), isNot(contains('show')));
        expect(pending, hasLength(64));
        tasks.items
          ..clear()
          ..add(
            Task(
              id: 'future',
              title: '下周开始',
              startDate: '2099-01-19',
              createdAt: 1,
            ),
          );
        final result = await service.rescheduleAll();
        expect(result.next, tz.TZDateTime.utc(2099, 1, 19, 9));
        expect(pending.keys.where((id) => id >= 2000), isEmpty);
        final intervals = pending.entries
            .where((entry) => entry.key >= 1100)
            .map((entry) => entry.value);
        expect(intervals, hasLength(48));
        expect(
          intervals.every(
            (request) => request['matchDateTimeComponents'] == null,
          ),
          isTrue,
        );
        expect(
          intervals.every(
            (request) => DateTime.parse(
              request['scheduledDateTime'] as String,
            ).isAfter(DateTime(2099, 1, 18, 23, 59)),
          ),
          isTrue,
        );
      },
    );

    test(
      'interval follows the selected window and restarts for future tasks',
      () async {
        tasks.items.add(
          Task(
            id: 'future',
            title: '准备资料',
            startDate: '2099-01-12',
            dueDate: '2099-01-15',
            createdAt: 1,
          ),
        );
        await service.setEnabled(true);
        final schedule = ReminderSchedule(
          frequency: ReminderFrequency.halfHourly,
          start: 9 * 60 + 10,
          end: 10 * 60 + 10,
        );
        final result = await service.setReminderSchedule(schedule);
        expect(result.next, tz.TZDateTime.utc(2099, 1, 12, 9, 10));
        expect(interval, {
          'firstDate': '2099-01-12',
          'start': 550,
          'end': 610,
          'minutes': 30,
        });
        expect(pending.keys, [
          2050,
        ]); // Deadline keeps its separate 08:00 alarm.
        expect(pending[2050]!['scheduledDateTime'], contains('08:00'));
        now = tz.TZDateTime.utc(2099, 1, 12, 9, 25);
        expect(
          (await service.rescheduleAll()).next,
          tz.TZDateTime.utc(2099, 1, 12, 9, 40),
        );
        now = tz.TZDateTime.utc(2099, 1, 12, 10, 10);
        expect(
          (await service.rescheduleAll()).next,
          tz.TZDateTime.utc(2099, 1, 13, 9, 10),
        );
        final hourly = schedule.copyWith(frequency: ReminderFrequency.hourly);
        await service.setReminderSchedule(hourly);
        expect(interval!['minutes'], 60);
        tasks.items.clear();
        expect((await service.rescheduleAll()).next, isNull);
        expect(interval, isNull);
        expect(pending, isEmpty);
        tasks.items.add(task(title: '撤销完成'));
        now = tz.TZDateTime.utc(2099, 1, 13, 8, 35);
        expect(
          (await service.rescheduleAll()).next,
          tz.TZDateTime.utc(2099, 1, 13, 9, 10),
        );
        expect(
          (await service.setReminderSchedule(
            hourly.copyWith(end: 400),
          )).isSuccess,
          isFalse,
        );
        expect((await service.getReminderSchedule()).end, 610);
        await service.setReminderSchedule(const ReminderSchedule());
        expect(interval, isNull);
        expect(pending.keys, [1000]);
      },
    );

    test('专注倒计时由系统显示至截止时间，暂停撤销，继续后使用新截止时间', () async {
      exactAllowed = true;
      Future<int> start(DateTime end) async {
        calls.clear();
        await service.scheduleFocusEnd(end, isBreak: false);
        final shown = calls.singleWhere((call) => call.method == 'show');
        final countdown = shown.arguments['platformSpecifics'] as Map;
        expect(countdown['usesChronometer'], isTrue);
        expect(countdown['chronometerCountDown'], isTrue);
        expect(countdown['when'], end.millisecondsSinceEpoch);
        expect(countdown['timeoutAfter'], end.difference(now).inMilliseconds);
        expect(countdown['ongoing'], isTrue);
        expect(countdown['playSound'], isFalse);
        expect(countdown['enableVibration'], isFalse);

        final alarm = pending[900]!;
        expect(shown.arguments['id'], isNot(alarm['id']));
        expect(
          countdown['channelId'],
          isNot(alarm['platformSpecifics']['channelId']),
        );
        expect(alarm['title'], '专注完成');
        expect(
          alarm['platformSpecifics']['scheduleMode'],
          'exactAllowWhileIdle',
        );
        return shown.arguments['id'] as int;
      }

      final countdownId = await start(now.add(const Duration(minutes: 25)));
      await service.cancelFocusEnd();
      expect(
        calls
            .where((call) => call.method == 'cancel')
            .map((call) => call.arguments['id']),
        unorderedEquals([countdownId, 900]),
      );
      expect(pending, isEmpty);
      now = now.add(const Duration(minutes: 10));
      expect(await start(now.add(const Duration(minutes: 20))), countdownId);
    });

    for (final isBreak in [false, true]) {
      final phase = isBreak ? '休息' : '专注';
      test('Android 16 的$phase倒计时上岛，暂停撤销，继续使用新的截止时间', () async {
        androidSdkVersion = 36;
        exactAllowed = true;
        Future<void> start(DateTime end) async {
          calls.clear();
          await service.scheduleFocusEnd(end, isBreak: isBreak);
          final live = calls.singleWhere(
            (c) => c.method == 'showLiveFocusCountdown',
          );
          expect(live.arguments, {
            'id': 901,
            'channelId': 'memo_focus_countdown',
            'title': '$phase中',
            'endMillis': end.millisecondsSinceEpoch,
          });
          expect(calls.where((c) => c.method == 'show'), isEmpty);
          expect(pending[900]!['title'], isBreak ? '休息结束' : '专注完成');
        }

        final firstEnd = now.add(const Duration(minutes: 5));
        await start(firstEnd);
        final created = calls.singleWhere(
          (c) => c.method == 'createNotificationChannel',
        );
        expect(created.arguments['id'], 'memo_focus_countdown');
        expect(created.arguments['playSound'], isFalse);
        expect(
          calls.indexOf(created),
          lessThan(
            calls.indexWhere((c) => c.method == 'showLiveFocusCountdown'),
          ),
        );

        await service.cancelFocusEnd();
        expect(
          calls
              .where((c) => c.method == 'cancel')
              .map((c) => c.arguments['id']),
          unorderedEquals([900, 901]),
        );
        expect(pending, isEmpty);
        await start(firstEnd.add(const Duration(minutes: 2)));
      });
    }

    test('未授权准点提醒仍显示专注倒计时，结束提醒沿用系统调度', () async {
      final end = now.add(const Duration(minutes: 3));
      await expectLater(
        service.scheduleFocusEnd(end, isBreak: false),
        throwsFormatException,
      );
      final shown = calls.singleWhere((call) => call.method == 'show');
      expect(
        shown.arguments['platformSpecifics']['when'],
        end.millisecondsSinceEpoch,
      );
      expect(
        pending[900]!['platformSpecifics']['scheduleMode'],
        'inexactAllowWhileIdle',
      );
      expect(
        calls.map((call) => call.method),
        isNot(contains('requestExactAlarmsPermission')),
      );
    });

    test('倒计时和到点提醒可独立关闭', () async {
      exactAllowed = true;
      final end = now.add(const Duration(minutes: 5));
      mutedChannels.add('memo_focus');
      await expectLater(
        service.scheduleFocusEnd(end, isBreak: false),
        throwsA(isA<FocusNotificationPermissionException>()),
      );
      expect(calls.where((call) => call.method == 'show'), hasLength(1));
      expect(pending, isEmpty);

      mutedChannels
        ..clear()
        ..add('memo_focus_countdown');
      calls.clear();
      await expectLater(
        service.scheduleFocusEnd(end, isBreak: false),
        throwsA(isA<FocusNotificationPermissionException>()),
      );
      expect(calls.where((call) => call.method == 'show'), isEmpty);
      expect(pending[900]!['title'], '专注完成');
    });

    test('发布倒计时失败不影响已安排的到点提醒', () async {
      exactAllowed = true;
      countdownShowFails = true;
      final end = now.add(const Duration(minutes: 5));
      await expectLater(
        service.scheduleFocusEnd(end, isBreak: false),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('到时提醒已安排'),
          ),
        ),
      );
      expect(pending[900]!['title'], '专注完成');
    });

    test('Android 7 由到点提醒替换倒计时，不留下过期计时通知', () async {
      androidSdkVersion = 25;
      exactAllowed = true;
      final end = now.add(const Duration(minutes: 5));
      await service.scheduleFocusEnd(end, isBreak: true);

      final shown = calls.singleWhere((call) => call.method == 'show');
      final alarm = pending[shown.arguments['id']]!;
      expect(
        shown.arguments['platformSpecifics']['when'],
        end.millisecondsSinceEpoch,
      );
      expect(
        shown.arguments['platformSpecifics']['chronometerCountDown'],
        isTrue,
      );
      expect(alarm['title'], '休息结束');
      expect(alarm['platformSpecifics']['onlyAlertOnce'], isFalse);
    });

    test(
      'focus and task alarms independently survive toggling and deadline cleanup',
      () async {
        exactAllowed = true;
        await service.scheduleFocusEnd(
          now.add(const Duration(minutes: 25)),
          isBreak: false,
        );
        expect(pending[900]!['title'], '专注完成');
        tasks.items.add(task(title: '截止事项', dueDate: '2099-01-11'));
        await service.setEnabled(true);
        expect(pending.keys, unorderedEquals([900, 1000, 2050]));
        await service.setEnabled(false);
        expect(pending.keys, [900]);
        await service.scheduleFocusEnd(
          now.add(const Duration(minutes: 5)),
          isBreak: true,
        );
        expect(pending[900]!['title'], '休息结束');
        await service.setEnabled(true);
        await service.cancelFocusEnd();
        expect(pending.containsKey(900), isFalse);
        expect(pending.length, 2);
        notificationsAllowed = false;
        calls.clear();
        await expectLater(
          service.scheduleFocusEnd(
            now.add(const Duration(minutes: 25)),
            isBreak: false,
          ),
          throwsFormatException,
        );
        expect(pending.containsKey(900), isFalse);
        expect(calls.map((call) => call.method), isNot(contains('show')));
      },
    );
  });
}
