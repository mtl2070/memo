import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../core/constants.dart';
import '../models/models.dart';
import '../repositories/task_repository.dart';
import '../utils/date_utils.dart';

class ReminderTime {
  const ReminderTime({required this.hour, required this.minute});

  final int hour;
  final int minute;

  String get displayLabel {
    final minuteText = minute.toString().padLeft(2, '0');
    return '$hour:$minuteText';
  }
}

enum ReminderFrequency {
  daily('每天一次', 0),
  halfHourly('每 30 分钟', 30),
  hourly('每小时', 60);

  const ReminderFrequency(this.label, this.minutes);
  final String label;
  final int minutes;
}

class ReminderSchedule {
  const ReminderSchedule({
    this.frequency = ReminderFrequency.daily,
    this.start = 9 * 60,
    this.end = 18 * 60,
  });

  final ReminderFrequency frequency;
  final int start;
  final int end;

  ReminderSchedule copyWith({
    ReminderFrequency? frequency,
    int? start,
    int? end,
  }) => ReminderSchedule(
    frequency: frequency ?? this.frequency,
    start: start ?? this.start,
    end: end ?? this.end,
  );

  bool get validWindow => start >= 0 && end < 24 * 60 && start < end;

  Iterable<int> get slots sync* {
    if (frequency == ReminderFrequency.daily) return;
    for (var minute = start; minute <= end; minute += frequency.minutes) {
      yield minute;
    }
  }
}

class FocusNotificationPermissionException extends FormatException {
  const FocusNotificationPermissionException(super.message);
}

class NotificationService {
  NotificationService(this._taskRepo, {tz.TZDateTime Function()? clock})
    : _clock = clock ?? (() => tz.TZDateTime.now(tz.local));

  final TaskRepository _taskRepo;
  final _plugin = FlutterLocalNotificationsPlugin();
  final tz.TZDateTime Function() _clock;
  static const _timezoneChannel = MethodChannel('memo/timezone');
  static const _settingsChannel = MethodChannel('memo/notifications');
  static const _focusId = 900;
  static const _focusCountdownId = 901;
  static const _focusCountdownChannel = AndroidNotificationChannel(
    'memo_focus_countdown',
    '专注倒计时',
    description: '显示专注或休息的剩余时间',
    importance: Importance.low,
    playSound: false,
    enableVibration: false,
    showBadge: false,
  );
  static const _dailyNotificationId = 1000;
  static const _dailyBody = '请注意今日待办';
  static const windowsDailyDays = 30;
  static const _intervalIdStart = 1100;
  static const _intervalCapacity = 240;
  static const _dueNotificationIdStart = 2000;
  static const _maxDueReminders = 50;
  static const _nextDueIdPreference = 'notification_next_due_id';
  static const _permissionRequested = 'notification_permission_requested';
  bool _initialized = false;
  Future<void>? _initializing;
  Future<void> _queue = Future.value();
  final _dueWarning = ValueNotifier<String?>(null);
  ValueListenable<String?> get dueWarning => _dueWarning;

  // 偏好、关闭操作和后台刷新按调用顺序生效，避免取消刚排好的提醒。
  Future<T> _serialize<T>(Future<T> Function() operation) {
    final next = _queue.then((_) => operation());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  bool get _supportsNativeNotifications {
    if (kIsWeb) return false;
    return {
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }.contains(defaultTargetPlatform);
  }

  bool get _supportsRepeatingDaily {
    return {
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }.contains(defaultTargetPlatform);
  }

  Future<void> initialize() {
    if (_initialized) {
      return _supportsNativeNotifications
          ? _configureLocalTimezone()
          : Future.value();
    }
    return _initializing ??= _initialize().whenComplete(
      () => _initializing = null,
    );
  }

  Future<void> _initialize() async {
    if (!_supportsNativeNotifications) {
      _initialized = true;
      return;
    }

    tz_data.initializeTimeZones();
    await _configureLocalTimezone();

    const initSettings = InitializationSettings(
      android: AndroidInitializationSettings('ic_memo_notification'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      macOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      windows: WindowsInitializationSettings(
        appName: 'Memo 目标待办',
        appUserModelId: 'com.memo.memo_app',
        guid: '6f8b2f4a-1c3d-4e5f-9a0b-2d4e6f8a1c3b',
      ),
    );

    await _plugin.initialize(initSettings);
    _initialized = true;
  }

  Future<void> _configureLocalTimezone() async {
    try {
      final timezoneName = await _timezoneChannel.invokeMethod<String>(
        'getLocalTimezone',
      );
      if (timezoneName != null && timezoneName.isNotEmpty) {
        tz.setLocalLocation(tz.getLocation(timezoneName));
        return;
      }
    } catch (_) {}

    _configureLocalTimezoneFallback();
  }

  void _configureLocalTimezoneFallback() {
    final offset = DateTime.now().timeZoneOffset;
    final hours = offset.inHours.abs();
    final sign = offset.isNegative ? '+' : '-';
    final locationName = 'Etc/GMT$sign$hours';
    try {
      tz.setLocalLocation(tz.getLocation(locationName));
    } catch (_) {
      tz.setLocalLocation(tz.UTC);
    }
  }

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(AppConstants.prefNotificationsEnabled) ?? false;
  }

  Future<bool> hasRequestedPermission() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_permissionRequested) ?? false;
  }

  Future<ReminderTime> getReminderTime() async {
    final prefs = await SharedPreferences.getInstance();
    return ReminderTime(
      hour:
          prefs.getInt(AppConstants.prefReminderHour) ??
          AppConstants.defaultNotificationHour,
      minute:
          prefs.getInt(AppConstants.prefReminderMinute) ??
          AppConstants.defaultNotificationMinute,
    );
  }

  Future<ReminderSchedule> getReminderSchedule() async {
    final prefs = await SharedPreferences.getInstance();
    final values = prefs.getStringList(AppConstants.prefReminderSchedule);
    if (values == null || values.length != 3) return const ReminderSchedule();
    final schedule = ReminderSchedule(
      frequency:
          ReminderFrequency.values
              .where((item) => item.name == values[0])
              .firstOrNull ??
          ReminderFrequency.daily,
      start: int.tryParse(values[1]) ?? -1,
      end: int.tryParse(values[2]) ?? -1,
    );
    return schedule.validWindow ? schedule : const ReminderSchedule();
  }

  Future<NotificationScheduleResult> setReminderSchedule(
    ReminderSchedule schedule,
  ) => _serialize(() async {
    if (!schedule.validWindow) {
      return const NotificationScheduleResult.failure('结束时间须晚于开始时间，并在同一天内');
    }
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getStringList(AppConstants.prefReminderSchedule);
    await prefs.setStringList(AppConstants.prefReminderSchedule, [
      schedule.frequency.name,
      '${schedule.start}',
      '${schedule.end}',
    ]);
    final result = await _refresh(manual: true);
    if (!result.isSuccess) {
      if (previous == null) {
        await prefs.remove(AppConstants.prefReminderSchedule);
      } else {
        await prefs.setStringList(AppConstants.prefReminderSchedule, previous);
      }
      await _refresh();
    }
    return result;
  });

  Future<void> openNotificationSettings() async {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      await Process.start('explorer.exe', ['ms-settings:notifications']);
    } else {
      await _settingsChannel.invokeMethod<void>('openNotificationSettings');
    }
  }

  Future<void> scheduleFocusEnd(
    DateTime end, {
    required bool isBreak,
  }) => _serialize(() async {
    if (!_supportsNativeNotifications) {
      throw const FormatException('当前设备不支持系统通知');
    }
    await initialize();
    if (!await requestPermissionsIfNeeded()) {
      throw const FocusNotificationPermissionException('请在系统设置中允许 Memo 发送通知');
    }
    final channels = await _android?.getNotificationChannels();
    bool muted(String id) =>
        channels?.any((c) => c.id == id && c.importance == Importance.none) ??
        false;
    final now = _clock();
    if (!end.isAfter(now)) return;
    final exact = await canUseExactReminders();
    final endMuted = muted('memo_focus');
    if (!endMuted) {
      if (defaultTargetPlatform == TargetPlatform.windows) {
        await _plugin.cancel(_focusId);
      }
      await _plugin.zonedSchedule(
        _focusId,
        isBreak ? '休息结束' : '专注完成',
        isBreak ? '可以开始下一轮专注了' : '现在可以休息一下',
        tz.TZDateTime.from(end, now.location),
        _focusDetails,
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    final countdownMuted = muted(_focusCountdownChannel.id);
    if (defaultTargetPlatform == TargetPlatform.android && !countdownMuted) {
      try {
        await _showFocusCountdown(end, isBreak: isBreak);
      } on PlatformException catch (error) {
        debugPrint('专注倒计时通知发布失败: $error');
        if (!endMuted) {
          throw const FormatException('通知栏倒计时未能显示，到时提醒已安排。');
        }
      }
    }
    if (endMuted || countdownMuted) {
      final categories = [
        if (endMuted) '“番茄时钟”',
        if (countdownMuted) '“专注倒计时”',
      ].join('和');
      throw FocusNotificationPermissionException('请在系统通知设置中开启$categories类别');
    }
    if (!exact) {
      throw const FormatException('到时通知可能延迟，可在设置中允许准点提醒。暂停并继续可重新安排本轮提醒。');
    }
  });

  Future<void> _showFocusCountdown(
    DateTime end, {
    required bool isBreak,
  }) async {
    final sdk = (await _settingsChannel.invokeMethod<int>(
      'getAndroidSdkVersion',
    ))!;
    final remaining = end.difference(_clock()).inMilliseconds;
    if (remaining <= 0) return;
    final title = isBreak ? '休息中' : '专注中';
    const channel = _focusCountdownChannel;
    if (sdk >= 36) {
      await _android!.createNotificationChannel(channel);
      await _settingsChannel.invokeMethod<void>('showLiveFocusCountdown', {
        'id': _focusCountdownId,
        'channelId': channel.id,
        'title': title,
        'endMillis': end.millisecondsSinceEpoch,
      });
      return;
    }
    final autoExpires = sdk >= 26;
    // Android 7 无法让通知自行到期，复用 ID 以便到点时由完成提醒替换。
    await _plugin.show(
      autoExpires ? _focusCountdownId : _focusId,
      title,
      null,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: channel.importance,
          priority: Priority.low,
          playSound: channel.playSound,
          enableVibration: channel.enableVibration,
          silent: true,
          channelShowBadge: channel.showBadge,
          ongoing: true,
          autoCancel: false,
          usesChronometer: true,
          chronometerCountDown: true,
          when: end.millisecondsSinceEpoch,
          timeoutAfter: autoExpires ? remaining : null,
        ),
      ),
    );
  }

  Future<void> cancelFocusEnd() => _serialize(() async {
    if (_supportsNativeNotifications) {
      await initialize();
      await Future.wait([
        _plugin.cancel(_focusId),
        if (defaultTargetPlatform == TargetPlatform.android)
          _plugin.cancel(_focusCountdownId),
      ]);
    }
  });

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  Future<bool> canUseExactReminders() async {
    if (!_supportsNativeNotifications ||
        defaultTargetPlatform != TargetPlatform.android) {
      return true;
    }
    await initialize();
    return await _android?.canScheduleExactNotifications() ?? true;
  }

  Future<String?> deliveryProblem() async {
    if (!_supportsNativeNotifications) return '当前设备不支持系统通知';
    await initialize();
    if (await _android?.areNotificationsEnabled() == false) {
      return '请在系统设置中允许 Memo 发送通知';
    }
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if ((await ios?.checkPermissions())?.isEnabled == false) {
      return '请在系统设置中允许 Memo 发送通知';
    }
    return _channelProblem(includeFocus: true);
  }

  Future<String?> _channelProblem({bool includeFocus = false}) async {
    final channels = await _android?.getNotificationChannels();
    if (channels == null) return null;
    final muted = {
      for (final channel in channels)
        if (channel.importance == Importance.none) channel.id,
    };
    final categories = [
      if (muted.contains('memo_daily')) '“每日提醒”',
      if (muted.contains('memo_due')) '“截止提醒”',
      if (includeFocus && muted.contains('memo_focus')) '“番茄时钟”',
      if (includeFocus && muted.contains(_focusCountdownChannel.id)) '“专注倒计时”',
    ];
    return categories.isEmpty ? null : '请在系统通知设置中开启${categories.join('、')}类别';
  }

  Future<NotificationScheduleResult> requestExactReminders() =>
      _serialize(() async {
        await _android?.requestExactAlarmsPermission();
        return _refresh(manual: true);
      });

  Future<NotificationScheduleResult> setReminderTime(ReminderTime time) =>
      _serialize(() async {
        final prefs = await SharedPreferences.getInstance();
        final previous = await getReminderTime();
        await prefs.setInt(AppConstants.prefReminderHour, time.hour);
        await prefs.setInt(AppConstants.prefReminderMinute, time.minute);
        final result = await _refresh(manual: true);
        if (!result.isSuccess) {
          await prefs.setInt(AppConstants.prefReminderHour, previous.hour);
          await prefs.setInt(AppConstants.prefReminderMinute, previous.minute);
          await _refresh();
        }
        return result;
      });

  Future<NotificationScheduleResult> setEnabled(bool enabled) => _serialize(
    () async {
      final prefs = await SharedPreferences.getInstance();
      if (!enabled) {
        await prefs.setBool(AppConstants.prefNotificationsEnabled, false);
        if (_supportsNativeNotifications) {
          await initialize();
          await _clearTaskReminders();
        }
        return const NotificationScheduleResult.success();
      }

      await initialize();
      if (!_supportsNativeNotifications) {
        return const NotificationScheduleResult.failure('当前设备不支持系统通知');
      }
      if (!await requestPermissionsIfNeeded()) {
        await prefs.setBool(AppConstants.prefNotificationsEnabled, false);
        return const NotificationScheduleResult.failure('请在系统设置中允许 Memo 发送通知');
      }
      await prefs.setBool(AppConstants.prefNotificationsEnabled, true);
      final result = await _refresh(manual: true);
      if (!result.isSuccess) {
        await prefs.setBool(AppConstants.prefNotificationsEnabled, false);
        await _clearTaskReminders();
      }
      return result;
    },
  );

  Future<NotificationScheduleResult> rescheduleAll() => _serialize(_refresh);

  Future<void> _clearTaskReminders() async {
    _dueWarning.value = null;
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _settingsChannel.invokeMethod<void>('setTaskInterval');
    }
    final pending = await _plugin.pendingNotificationRequests();
    for (final item in pending) {
      if (_isDailyId(item.id) ||
          _isIntervalId(item.id) ||
          item.id >= _dueNotificationIdStart) {
        await _plugin.cancel(item.id);
      }
    }
  }

  bool _isIntervalId(int id) =>
      id >= _intervalIdStart && id < _intervalIdStart + _intervalCapacity;

  bool _isDailyId(int id) =>
      id >= _dailyNotificationId &&
      id < _dailyNotificationId + windowsDailyDays;

  Future<NotificationScheduleResult> _refresh({bool manual = false}) async {
    if (!await isEnabled() || !_supportsNativeNotifications) {
      return const NotificationScheduleResult.success();
    }
    try {
      await initialize();
      if (await _android?.areNotificationsEnabled() == false) {
        return const NotificationScheduleResult.failure('请在系统设置中允许 Memo 发送通知');
      }

      final mode = await canUseExactReminders()
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;
      final time = await getReminderTime();
      final pending = await _plugin.pendingNotificationRequests();
      final tasks = await _taskRepo.getAllTasks(completed: false);
      final now = _clock();
      final schedule = await getReminderSchedule();
      final tz.TZDateTime? next;
      if (schedule.frequency != ReminderFrequency.daily) {
        for (final item in pending.where((p) => _isDailyId(p.id))) {
          await _plugin.cancel(item.id);
        }
        next = await _syncIntervals(schedule, tasks, pending, now, mode, time);
      } else {
        if (defaultTargetPlatform == TargetPlatform.android) {
          await _settingsChannel.invokeMethod<void>('setTaskInterval');
        }
        for (final item in pending.where((item) => _isIntervalId(item.id))) {
          await _plugin.cancel(item.id);
        }
        next = nextDailyReminder(time, now);
        final changed = defaultTargetPlatform == TargetPlatform.windows
            ? await _syncWindowsDaily(pending, next, time, mode)
            : await _syncDaily(pending, now, next, time, mode, manual: manual);
        if (manual &&
            changed &&
            time.hour == now.hour &&
            time.minute == now.minute) {
          // 仅即时通知可使用当前任务快照，重复预约绝不携带任务标题。
          await _plugin.show(
            _dailyNotificationId,
            '待办提醒',
            buildDailyReminderBody(
              tasks,
              today: DateUtilsHelper.todayString(now),
            ),
            _dailyDetails,
          );
        }
        await _syncDueReminders(tasks, pending, time, now, mode);
      }
      final warnings = [?_dueWarning.value, ?await _channelProblem()];
      return NotificationScheduleResult.success(
        next: next,
        message: warnings.isEmpty ? null : warnings.join(' · '),
      );
    } catch (error) {
      debugPrint('通知调度失败: $error');
      return NotificationScheduleResult.failure(error.toString());
    }
  }

  Future<bool> _syncDaily(
    List<PendingNotificationRequest> pending,
    tz.TZDateTime now,
    tz.TZDateTime next,
    ReminderTime time,
    AndroidScheduleMode mode, {
    required bool manual,
  }) async {
    final daily = pending
        .where((p) => p.id == _dailyNotificationId)
        .firstOrNull;
    final dailyTime = 'daily/${time.displayLabel}/${now.location.name}/';
    final signature = '$dailyTime${mode.name}';
    final sameSchedule = daily != null && daily.payload == signature;
    final clockPassed = next.day != now.day || next.month != now.month;
    // 保留可能尚在等待投递的通用提醒。旧版含标题的重复预约必须替换，
    // 否则即使任务已完成，只在提醒时刻之后打开应用也会一直沿用旧正文。
    final preservePending =
        !manual &&
        clockPassed &&
        daily != null &&
        ((daily.payload ?? '').isEmpty ||
            (daily.payload!.startsWith(dailyTime) &&
                mode == AndroidScheduleMode.exactAllowWhileIdle));
    if (daily?.body == _dailyBody && (sameSchedule || preservePending)) {
      return false;
    }
    await _plugin.zonedSchedule(
      _dailyNotificationId,
      '待办提醒',
      _dailyBody,
      next,
      _dailyDetails,
      androidScheduleMode: mode,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: signature,
    );
    return !sameSchedule;
  }

  Future<bool> _syncWindowsDaily(
    List<PendingNotificationRequest> pending,
    tz.TZDateTime next,
    ReminderTime time,
    AndroidScheduleMode mode,
  ) async {
    // Windows 不支持按天重复，且只返回预约编号。按日轮换 30 个编号，
    // 同时比对已存的时间，避免每次回到前台都取消、重建整批预约。
    const key = 'windows_daily_slots';
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getStringList(key)?.toSet() ?? <String>{};
    final existing = {
      for (final p in pending)
        if (_isDailyId(p.id)) p.id,
    };
    final slots = <String>[];
    final firstDay =
        DateTime.utc(next.year, next.month, next.day).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
    var changed = false;
    for (var i = 0; i < windowsDailyDays; i++) {
      final when = tz.TZDateTime(
        next.location,
        next.year,
        next.month,
        next.day + i,
        time.hour,
        time.minute,
      );
      final id = _dailyNotificationId + (firstDay + i) % windowsDailyDays;
      final slot = '$id/${when.millisecondsSinceEpoch}';
      slots.add(slot);
      if (existing.contains(id)) {
        if (previous.contains(slot)) continue;
        await _plugin.cancel(id);
      }
      if (i == 0) changed = true;
      await _plugin.zonedSchedule(
        id,
        '待办提醒',
        _dailyBody,
        when,
        _dailyDetails,
        androidScheduleMode: mode,
      );
    }
    if (!listEquals(slots, prefs.getStringList(key))) {
      await prefs.setStringList(key, slots);
    }
    return changed;
  }

  static const _dailyDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'memo_daily',
      '每日提醒',
      channelDescription: '每日待办提醒',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );

  static const _dueDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'memo_due',
      '截止提醒',
      channelDescription: '待办截止日期提醒',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );

  static const _focusDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'memo_focus',
      '番茄时钟',
      channelDescription: '专注或休息结束时提醒',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );

  Future<tz.TZDateTime?> _syncIntervals(
    ReminderSchedule schedule,
    List<Task> tasks,
    List<PendingNotificationRequest> pending,
    tz.TZDateTime now,
    AndroidScheduleMode mode,
    ReminderTime deadlineTime,
  ) async {
    final today = DateUtilsHelper.todayString(now);
    final firstDate = tasks
        .map((task) => task.startDate ?? today)
        .fold<String?>(
          null,
          (first, date) =>
              first == null || date.compareTo(first) < 0 ? date : first,
        );
    final startDay = firstDate != null && firstDate.compareTo(today) > 0
        ? DateTime.parse(firstDate)
        : now;
    final slots = schedule.slots.toList();
    tz.TZDateTime atSlot(int day, int minute) => tz.TZDateTime(
      now.location,
      startDay.year,
      startDay.month,
      startDay.day + day,
      minute ~/ 60,
      minute % 60,
    );
    tz.TZDateTime nextForSlot(int minute) {
      final first = atSlot(0, minute);
      return first.isAfter(now) ? first : atSlot(1, minute);
    }

    final next = firstDate == null
        ? null
        : slots.map(nextForSlot).reduce((a, b) => a.isBefore(b) ? a : b);
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _settingsChannel.invokeMethod<void>(
        'setTaskInterval',
        firstDate == null
            ? null
            : {
                'firstDate': firstDate,
                'start': schedule.start,
                'end': schedule.end,
                'minutes': schedule.frequency.minutes,
              },
      );
      await _syncDueReminders(tasks, pending, deadlineTime, now, mode);
      return next;
    }

    final old = {
      for (final item in pending.where((p) => _isIntervalId(p.id)))
        item.id: item,
    };
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final prefs = windows ? await SharedPreferences.getInstance() : null;
    // Windows 仅返回预约 ID，同 ID 再次预约会新增一条，须自行核对原时点。
    final previousWindowsSlots =
        prefs?.getStringList('windows_interval_slots')?.toSet() ?? <String>{};
    final nextWindowsSlots = <String>[];
    // iOS 最多容纳 64 个待发通知。先保留原截止提醒和番茄的名额。
    final apple = defaultTargetPlatform == TargetPlatform.iOS;
    final pendingDueTitles = {
      if (apple)
        for (final item in pending.where(
          (item) => item.id >= _dueNotificationIdStart,
        ))
          item.body,
    };
    final deadlineReserve = apple
        ? tasks
              .where(
                (task) =>
                    task.dueDate != null &&
                    (task.dueDate!.compareTo(today) >= 0 ||
                        pendingDueTitles.contains('「${task.title}」今日到期')),
              )
              .length
              .clamp(0, _maxDueReminders)
        : 0;
    final intervalCapacity = apple ? 63 - deadlineReserve : _intervalCapacity;
    final planned = <int, ({tz.TZDateTime when, bool repeats})>{};
    if (next != null) {
      final canRepeat =
          _supportsRepeatingDaily &&
          firstDate!.compareTo(today) <= 0 &&
          slots.length <= intervalCapacity;
      if (canRepeat) {
        for (var i = 0; i < slots.length; i++) {
          planned[_intervalIdStart + i] = (
            when: nextForSlot(slots[i]),
            repeats: true,
          );
        }
      } else {
        // Apple 每日重复触发器会丢弃首日。未来才开始的任务要使用带日期的单次预约。
        // Windows 也使用单次预约；每次打开应用或更新任务都会续排。
        final limit = apple ? intervalCapacity.clamp(1, 48) : intervalCapacity;
        for (var day = 0; planned.length < limit; day++) {
          for (var i = 0; i < slots.length && planned.length < limit; i++) {
            final when = atSlot(day, slots[i]);
            if (!when.isAfter(now)) continue;
            final ordinal =
                DateTime.utc(
                  when.year,
                  when.month,
                  when.day,
                ).millisecondsSinceEpoch ~/
                Duration.millisecondsPerDay;
            final id =
                _intervalIdStart +
                (ordinal * slots.length + i) % _intervalCapacity;
            planned[id] = (when: when, repeats: false);
          }
        }
      }
    }
    // 先撤销旧频率的预约，为新的时段和独立的番茄通知留出系统名额。
    for (final id in old.keys.where((id) => !planned.containsKey(id))) {
      await _plugin.cancel(id);
    }
    final limit = defaultTargetPlatform == TargetPlatform.iOS
        ? (63 - planned.length).clamp(0, _maxDueReminders)
        : _maxDueReminders;
    await _syncDueReminders(
      tasks,
      pending,
      deadlineTime,
      now,
      mode,
      limit: limit,
    );
    for (final entry in planned.entries) {
      final when = entry.value.when;
      final repeats = entry.value.repeats;
      final key = repeats
          ? '${when.hour}:${when.minute}'
          : when.toIso8601String();
      final payload = 'interval/$key/${now.location.name}';
      if (windows) {
        final signature = '${entry.key}/$payload';
        nextWindowsSlots.add(signature);
        if (old.containsKey(entry.key)) {
          if (previousWindowsSlots.contains(signature)) continue;
          await _plugin.cancel(entry.key);
        }
      }
      if (old[entry.key]?.payload == payload) continue;
      await _plugin.zonedSchedule(
        entry.key,
        '待办提醒',
        '还有未完成的今日待办',
        when,
        _dailyDetails,
        androidScheduleMode: mode,
        matchDateTimeComponents: repeats ? DateTimeComponents.time : null,
        payload: payload,
      );
    }
    if (prefs != null) {
      await prefs.setStringList('windows_interval_slots', nextWindowsSlots);
    }
    return next;
  }

  Future<void> _syncDueReminders(
    List<Task> tasks,
    List<PendingNotificationRequest> pending,
    ReminderTime time,
    tz.TZDateTime now,
    AndroidScheduleMode mode, {
    int limit = _maxDueReminders,
  }) async {
    final old = {
      for (final p in pending)
        if (p.id >= _dueNotificationIdStart) p.id: p,
    };
    final prefs = await SharedPreferences.getInstance();
    // 旧版使用 2000–2049。新预约使用递增 ID，避免取消时一并撤掉通知栏里已送达的旧事项。
    var nextId =
        prefs.getInt(_nextDueIdPreference) ??
        (_dueNotificationIdStart + _maxDueReminders);
    var count = 0;
    var failures = 0;
    var deferred = 0;
    final updates =
        <({int id, String body, tz.TZDateTime when, String payload})>[];
    for (final task in tasks) {
      if (task.dueDate == null) continue;
      final date = DateTime.parse(task.dueDate!);
      final when = tz.TZDateTime(
        now.location,
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      final body = '「${task.title}」今日到期';
      final signature = jsonEncode([
        task.id,
        task.dueDate,
        time.displayLabel,
        now.location.name,
      ]);
      final payload = '$signature/${mode.name}';
      final previous = old.values
          .where(
            (p) =>
                (p.payload?.startsWith('$signature/') ?? false) ||
                ((p.payload ?? '').isEmpty && p.body == body),
          )
          .firstOrNull;
      if (!when.isAfter(now)) {
        // 已到时的待发记录可能仍在等待系统投递，保留原闹钟。
        if (previous != null &&
            (defaultTargetPlatform != TargetPlatform.iOS || count < limit)) {
          old.remove(previous.id);
          if (defaultTargetPlatform == TargetPlatform.iOS) count++;
        }
        continue;
      }
      if (count >= limit) {
        deferred++;
        continue;
      }
      count++;
      if (previous != null) old.remove(previous.id);
      if (previous?.payload == payload && previous?.body == body) continue;
      final int id;
      if (previous != null) {
        id = previous.id;
      } else {
        id = nextId++;
        await prefs.setInt(_nextDueIdPreference, nextId);
      }
      updates.add((id: id, body: body, when: when, payload: payload));
    }
    for (final id in old.keys) {
      await _plugin.cancel(id);
    }
    for (final update in updates) {
      try {
        await _plugin.zonedSchedule(
          update.id,
          '待办截止提醒',
          update.body,
          update.when,
          _dueDetails,
          androidScheduleMode: mode,
          payload: update.payload,
        );
      } catch (error) {
        failures++;
        debugPrint('截止提醒 ${update.id} 安排失败: $error');
      }
    }
    final warnings = [
      if (deferred > 0)
        '最多同时预约 $limit 项截止提醒，还有 $deferred 项未安排。打开应用或更新待办时会尝试补排。',
      if (failures > 0) '$failures 个截止提醒安排失败',
    ];
    _dueWarning.value = warnings.isEmpty ? null : warnings.join(' ');
  }

  Future<bool> requestPermissionsIfNeeded() async {
    if (!_supportsNativeNotifications) return true;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_permissionRequested) != true) {
      await prefs.setBool(_permissionRequested, true);
    }
    var granted = true;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final androidResult = await android?.requestNotificationsPermission();
    if (androidResult != null) granted = granted && androidResult;

    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    final iosResult = await ios?.requestPermissions(
      alert: true,
      badge: true,
      sound: true,
    );
    if (iosResult != null) granted = granted && iosResult;

    if (Platform.isMacOS) {
      final macos = _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >();
      final macosResult = await macos?.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
      if (macosResult != null) granted = granted && macosResult;
    }

    return granted;
  }
}

tz.TZDateTime nextDailyReminder(ReminderTime time, tz.TZDateTime now) {
  final today = tz.TZDateTime(
    now.location,
    now.year,
    now.month,
    now.day,
    time.hour,
    time.minute,
  );
  return today.isAfter(now)
      ? today
      : tz.TZDateTime(
          now.location,
          now.year,
          now.month,
          now.day + 1,
          time.hour,
          time.minute,
        );
}

/// 有截止日且已到期/今日到期的待办 → 提醒具体待办；否则提示查看今日待办。
String buildDailyReminderBody(List<Task> incompleteTasks, {String? today}) {
  final effectiveToday = today ?? DateUtilsHelper.todayString();
  final dueTasks =
      incompleteTasks
          .where(
            (task) =>
                task.dueDate != null &&
                task.dueDate!.compareTo(effectiveToday) <= 0,
          )
          .toList()
        ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));

  if (dueTasks.isEmpty) {
    return '请注意今日待办';
  }

  if (dueTasks.length == 1) {
    return '「${dueTasks.first.title}」待处理';
  }

  return '「${dueTasks.first.title}」等 ${dueTasks.length} 项待办待处理';
}

class NotificationScheduleResult {
  const NotificationScheduleResult.success({this.next, this.message})
    : isSuccess = true;

  const NotificationScheduleResult.failure(this.message)
    : isSuccess = false,
      next = null;

  final bool isSuccess;
  final String? message;
  final DateTime? next;
}
