import 'dart:convert';

import '../models/models.dart';
import '../utils/date_utils.dart';

class FocusSubject {
  const FocusSubject(
    this.id,
    this.isHabit,
    this.title,
    this.goalName, {
    this.sameNameIndex,
  });

  final String id;
  final bool isHabit;
  final String title;
  final String? goalName;
  final int? sameNameIndex;

  static List<FocusSubject> choices(List<TodayItem> items) {
    final counts = <(String, bool, String?), int>{};
    final positions = <(String, bool, String?), int>{};
    for (final item in items) {
      final key = (item.title, item.isHabit, item.goalName);
      counts.update(key, (count) => count + 1, ifAbsent: () => 1);
    }
    return items.map((item) {
      final key = (item.title, item.isHabit, item.goalName);
      final index = counts[key] == 1
          ? null
          : positions.update(key, (count) => count + 1, ifAbsent: () => 1);
      return FocusSubject(
        item.id,
        item.isHabit,
        item.title,
        item.goalName,
        sameNameIndex: index,
      );
    }).toList();
  }

  String get detail => [
    isHabit ? '习惯' : '待办',
    ?goalName,
    if (sameNameIndex != null) '同名第 $sameNameIndex 项',
  ].join(' · ');

  Map<String, Object?> toJson() => {
    'id': id,
    'isHabit': isHabit,
    'title': title,
    'goalName': goalName,
    'sameNameIndex': sameNameIndex,
  };

  factory FocusSubject.fromJson(Map<String, dynamic> data) => FocusSubject(
    data['id'] as String,
    data['isHabit'] as bool,
    data['title'] as String,
    data['goalName'] as String?,
    sameNameIndex: data['sameNameIndex'] as int?,
  );
}

typedef FocusPlan = ({int minutes, int rounds, int shortBreak, int longBreak});

class FocusSession {
  const FocusSession._({
    this.plan = defaultPlan,
    this.round = 1,
    this.isBreak = false,
    this.completed = 0,
    this.completedDay,
    this.dayCount = 0,
    this.subject,
    this.deadline,
    this.pausedTime,
  });

  static const FocusPlan defaultPlan = (
    minutes: 25,
    rounds: 4,
    shortBreak: 5,
    longBreak: 15,
  );
  static const maxMinutes = 240;
  static const maxRounds = 99;
  static const initial = FocusSession._();

  final FocusPlan plan;
  final int round;
  final bool isBreak;
  final int completed;
  final String? completedDay;
  final int dayCount;
  final FocusSubject? subject;
  final DateTime? deadline;
  final Duration? pausedTime;

  bool get isReady => deadline == null && pausedTime == null;
  bool get canConfigure => isReady && !isBreak;
  String get phaseName =>
      isBreak ? (round == plan.rounds ? '长休息' : '短休息') : '专注';
  Duration get duration => Duration(
    minutes: isBreak
        ? (round == plan.rounds ? plan.longBreak : plan.shortBreak)
        : plan.minutes,
  );

  int completedOn(DateTime now) =>
      DateUtilsHelper.todayString(now) == completedDay ? dayCount : 0;

  Duration remaining(DateTime now) {
    final value = deadline?.difference(now) ?? pausedTime ?? duration;
    return Duration(
      milliseconds: value.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
  }

  FocusSession select(FocusSubject? item) => FocusSession._(
    plan: plan,
    round: round,
    completed: completed,
    completedDay: completedDay,
    dayCount: dayCount,
    subject: item,
  );

  FocusSession configure(FocusPlan next) {
    if (!canConfigure || next == plan) return this;
    return FocusSession._(
      plan: next,
      round: (round - 1) % next.rounds + 1,
      completed: completed,
      completedDay: completedDay,
      dayCount: dayCount,
      subject: subject,
    );
  }

  FocusSession _setClock({DateTime? until, Duration? paused}) => FocusSession._(
    plan: plan,
    round: round,
    isBreak: isBreak,
    completed: completed,
    completedDay: completedDay,
    dayCount: dayCount,
    subject: subject,
    deadline: until,
    pausedTime: paused,
  );

  FocusSession start(DateTime now) =>
      _setClock(until: now.add(pausedTime ?? duration));

  FocusSession pause(DateTime now) => _setClock(paused: remaining(now));

  // 提前结束专注保留当前事项，方便重新开始。结束休息后选择下一轮。
  FocusSession endEarly() => FocusSession._(
    plan: plan,
    round: isBreak ? round % plan.rounds + 1 : round,
    completed: completed,
    completedDay: completedDay,
    dayCount: dayCount,
    subject: isBreak ? null : subject,
  );

  FocusSession settle(DateTime now) {
    final end = deadline;
    if (end == null || end.isAfter(now)) return this;
    if (isBreak) return endEarly();
    return FocusSession._(
      plan: plan,
      round: round,
      isBreak: true,
      completed: completed + 1,
      completedDay: DateUtilsHelper.todayString(end),
      dayCount: completedOn(end) + 1,
      subject: subject,
    );
  }

  // 仅重置空闲轮次，保护跨天运行或暂停的计时。
  FocusSession refreshDay(DateTime now) {
    if (!isReady ||
        completedDay == null ||
        completedDay == DateUtilsHelper.todayString(now)) {
      return this;
    }
    return FocusSession._(plan: plan, completed: completed);
  }

  FocusSession withDailyTotal(String day, int count) => FocusSession._(
    plan: plan,
    round: round,
    isBreak: isBreak,
    completed: completed,
    completedDay: day,
    dayCount: count,
    subject: subject,
    deadline: deadline,
    pausedTime: pausedTime,
  );

  String encode() => jsonEncode({
    'minutes': plan.minutes,
    'rounds': plan.rounds,
    'shortBreak': plan.shortBreak,
    'longBreak': plan.longBreak,
    'round': round,
    'isBreak': isBreak,
    'completed': completed,
    'completedDay': completedDay,
    'dayCount': dayCount,
    'subject': subject?.toJson(),
    'deadline': deadline?.millisecondsSinceEpoch,
    'pausedTime': pausedTime?.inMilliseconds,
  });

  factory FocusSession.decode(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final deadlineMs = data['deadline'] as int?;
    final pausedMs = data['pausedTime'] as int?;
    final item = data['subject'] as Map<String, dynamic>?;
    final isBreak = data['isBreak'] as bool;
    final completed = data['completed'] as int;
    final rounds = data['rounds'] as int? ?? defaultPlan.rounds;
    if (rounds < 1 || rounds > maxRounds) throw const FormatException('专注轮数无效');
    final result = FocusSession._(
      plan: (
        minutes: data['minutes'] as int? ?? defaultPlan.minutes,
        rounds: rounds,
        shortBreak: data['shortBreak'] as int? ?? defaultPlan.shortBreak,
        longBreak: data['longBreak'] as int? ?? defaultPlan.longBreak,
      ),
      // 旧版只记录累计轮数。
      round:
          data['round'] as int? ??
          (isBreak ? completed - 1 : completed) % rounds + 1,
      isBreak: isBreak,
      completed: completed,
      completedDay: data['completedDay'] as String?,
      dayCount: data['dayCount'] as int,
      subject: item == null ? null : FocusSubject.fromJson(item),
      deadline: deadlineMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(deadlineMs),
      pausedTime: pausedMs == null ? null : Duration(milliseconds: pausedMs),
    );
    if (result.round < 1 ||
        result.round > rounds ||
        [
          result.plan.minutes,
          result.plan.shortBreak,
          result.plan.longBreak,
        ].any((n) => n < 1 || n > maxMinutes) ||
        completed < result.dayCount ||
        result.dayCount < 0 ||
        (result.completedDay != null && !isFocusDay(result.completedDay!)) ||
        (result.dayCount > 0 && result.completedDay == null) ||
        (pausedMs != null &&
            (deadlineMs != null ||
                pausedMs < 0 ||
                pausedMs > result.duration.inMilliseconds))) {
      throw const FormatException('专注计时数据无效');
    }
    return result;
  }
}

bool isFocusDay(String day) {
  final parsed = DateTime.tryParse(day);
  return parsed != null && DateUtilsHelper.todayString(parsed) == day;
}
