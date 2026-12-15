import 'package:flutter/foundation.dart' show mapEquals, setEquals;

import '../core/enums.dart';

class Goal {
  Goal({
    required this.id,
    required this.name,
    this.description = '',
    this.difficulty = GoalDifficulty.medium,
    this.status = GoalStatus.notStarted,
    this.startDate,
    this.targetDate,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String description;
  final GoalDifficulty difficulty;
  final GoalStatus status;
  final String? startDate;
  final String? targetDate;
  final int createdAt;

  Goal copyWith({
    String? name,
    String? description,
    GoalDifficulty? difficulty,
    GoalStatus? status,
    String? startDate,
    String? targetDate,
    bool clearStartDate = false,
    bool clearTargetDate = false,
  }) {
    return Goal(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      difficulty: difficulty ?? this.difficulty,
      status: status ?? this.status,
      startDate: clearStartDate ? null : (startDate ?? this.startDate),
      targetDate: clearTargetDate ? null : (targetDate ?? this.targetDate),
      createdAt: createdAt,
    );
  }

  factory Goal.fromMap(Map<String, dynamic> map) {
    return Goal(
      id: map['id'] as String,
      name: map['name'] as String,
      description: map['description'] as String? ?? '',
      difficulty: GoalDifficulty.fromString(map['difficulty'] as String),
      status: GoalStatus.fromString(map['status'] as String),
      startDate: map['start_date'] as String?,
      targetDate: map['target_date'] as String?,
      createdAt: map['created_at'] as int,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'difficulty': difficulty.name,
      'status': status.name,
      'start_date': startDate,
      'target_date': targetDate,
      'created_at': createdAt,
    };
  }
}

class Phase {
  Phase({
    required this.id,
    required this.goalId,
    required this.name,
    this.startDate,
    this.endDate,
    this.completed = false,
    this.sortOrder = 0,
  });

  final String id;
  final String goalId;
  final String name;
  final String? startDate;
  final String? endDate;
  final bool completed;
  final int sortOrder;

  Phase copyWith({
    String? name,
    String? startDate,
    String? endDate,
    bool? completed,
    int? sortOrder,
    bool clearStartDate = false,
    bool clearEndDate = false,
  }) {
    return Phase(
      id: id,
      goalId: goalId,
      name: name ?? this.name,
      startDate: clearStartDate ? null : (startDate ?? this.startDate),
      endDate: clearEndDate ? null : (endDate ?? this.endDate),
      completed: completed ?? this.completed,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  factory Phase.fromMap(Map<String, dynamic> map) {
    return Phase(
      id: map['id'] as String,
      goalId: map['goal_id'] as String,
      name: map['name'] as String,
      startDate: map['start_date'] as String?,
      endDate: map['end_date'] as String?,
      completed: (map['completed'] as int? ?? 0) == 1,
      sortOrder: map['sort_order'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'goal_id': goalId,
      'name': name,
      'start_date': startDate,
      'end_date': endDate,
      'completed': completed ? 1 : 0,
      'sort_order': sortOrder,
    };
  }
}

class Task {
  Task({
    required this.id,
    required this.title,
    this.description = '',
    this.startDate,
    this.dueDate,
    this.priority = TaskPriority.medium,
    this.completed = false,
    this.goalId,
    required this.createdAt,
    this.updatedAt,
    this.completedAt,
    this.completedDate,
    this.tags = const [],
  });

  final String id;
  final String title;
  final String description;
  final String? startDate;
  final String? dueDate;
  final TaskPriority priority;
  final bool completed;
  final String? goalId;
  final int createdAt;
  final int? updatedAt;
  final int? completedAt;
  final String? completedDate;
  final List<String> tags;

  Task copyWith({
    String? title,
    String? description,
    String? startDate,
    String? dueDate,
    TaskPriority? priority,
    bool? completed,
    String? goalId,
    int? completedAt,
    String? completedDate,
    List<String>? tags,
    bool clearStartDate = false,
    bool clearDueDate = false,
    bool clearGoalId = false,
    bool clearCompletedAt = false,
    bool clearCompletedDate = false,
  }) {
    return Task(
      id: id,
      title: title ?? this.title,
      description: description ?? this.description,
      startDate: clearStartDate ? null : (startDate ?? this.startDate),
      dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
      priority: priority ?? this.priority,
      completed: completed ?? this.completed,
      goalId: clearGoalId ? null : (goalId ?? this.goalId),
      createdAt: createdAt,
      updatedAt: updatedAt,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      completedDate: clearCompletedDate
          ? null
          : (completedDate ?? this.completedDate),
      tags: tags ?? this.tags,
    );
  }

  factory Task.fromMap(
    Map<String, dynamic> map, {
    List<String> tags = const [],
  }) {
    return Task(
      id: map['id'] as String,
      title: map['title'] as String,
      description: map['description'] as String? ?? '',
      startDate: map['start_date'] as String?,
      dueDate: map['due_date'] as String?,
      priority: TaskPriority.fromString(map['priority'] as String),
      completed: (map['completed'] as int? ?? 0) == 1,
      goalId: map['goal_id'] as String?,
      createdAt: map['created_at'] as int,
      updatedAt: map['updated_at'] as int?,
      completedAt: map['completed_at'] as int?,
      completedDate: map['completed_date'] as String?,
      tags: tags,
    );
  }

  Set<String> get normalizedTags =>
      tags.map((name) => name.trim()).where((name) => name.isNotEmpty).toSet();

  Map<String, Object?> get editableFields => {
    'title': title,
    'description': description,
    'start_date': startDate,
    'due_date': dueDate,
    'priority': priority.name,
    'goal_id': goalId,
  };

  bool hasSameContent(Task other) =>
      mapEquals(editableFields, other.editableFields) &&
      setEquals(normalizedTags, other.normalizedTags);

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      ...editableFields,
      'completed': completed ? 1 : 0,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'completed_at': completedAt,
      'completed_date': completedDate,
    };
  }
}

class HabitTask {
  HabitTask({
    required this.id,
    required this.goalId,
    required this.title,
    this.type = HabitType.daily,
    this.frequency = 1,
    this.paused = false,
    this.weekdays = const [1, 2, 3, 4, 5, 6, 7],
    required this.createdAt,
  });

  final String id;
  final String goalId;
  final String title;
  final HabitType type;
  final int frequency;
  final bool paused;
  final List<int> weekdays;
  final int createdAt;

  HabitTask copyWith({
    String? title,
    HabitType? type,
    int? frequency,
    bool? paused,
    List<int>? weekdays,
  }) {
    return HabitTask(
      id: id,
      goalId: goalId,
      title: title ?? this.title,
      type: type ?? this.type,
      frequency: frequency ?? this.frequency,
      paused: paused ?? this.paused,
      weekdays: weekdays ?? this.weekdays,
      createdAt: createdAt,
    );
  }

  factory HabitTask.fromMap(Map<String, dynamic> map) {
    final weekdaysRaw = map['weekdays'] as String? ?? '1,2,3,4,5,6,7';
    return HabitTask(
      id: map['id'] as String,
      goalId: map['goal_id'] as String,
      title: map['title'] as String,
      type: HabitType.fromString(map['type'] as String),
      frequency: map['frequency'] as int? ?? 1,
      paused: map['paused'] == 1,
      weekdays: weekdaysRaw
          .split(',')
          .where((e) => e.isNotEmpty)
          .map(int.parse)
          .toList(),
      createdAt: map['created_at'] as int,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'goal_id': goalId,
      'title': title,
      'type': type.name,
      'frequency': frequency,
      'paused': paused ? 1 : 0,
      'weekdays': weekdays.join(','),
      'created_at': createdAt,
    };
  }
}

class HabitCompletion {
  HabitCompletion({
    required this.id,
    required this.habitId,
    required this.date,
    this.count = 1,
  });

  final String id;
  final String habitId;
  final String date;
  final int count;

  factory HabitCompletion.fromMap(Map<String, dynamic> map) {
    return HabitCompletion(
      id: map['id'] as String,
      habitId: map['habit_id'] as String,
      date: map['date'] as String,
      count: map['count'] as int? ?? 1,
    );
  }

  Map<String, dynamic> toMap() {
    return {'id': id, 'habit_id': habitId, 'date': date, 'count': count};
  }
}

class GoalWithProgress {
  GoalWithProgress({
    required this.goal,
    required this.progress,
    required this.phaseCount,
    required this.completedPhaseCount,
    required this.habitCount,
  });

  final Goal goal;
  final double progress;
  final int phaseCount;
  final int completedPhaseCount;
  final int habitCount;
}

class TodayItem {
  TodayItem({
    required this.id,
    required this.title,
    required this.isHabit,
    required this.completed,
    this.completedEarly = false,
    this.goalName,
    this.priority,
    this.createdAt,
    this.updatedAt,
    this.startDate,
    this.dueDate,
    this.tags = const [],
    this.isDueToday = false,
    this.isOverdue = false,
    this.justTurnedOverdue = false,
    this.startsToday = false,
  });

  final String id;
  final String title;
  final bool isHabit;
  final bool completed;
  // 规划日之前已完成的待办，完成记录归属原日期。
  final bool completedEarly;
  final String? goalName;
  final TaskPriority? priority;
  final int? createdAt;
  final int? updatedAt;
  final String? startDate;
  final String? dueDate;
  final List<String> tags;
  final bool isDueToday;
  final bool isOverdue;
  final bool justTurnedOverdue;
  final bool startsToday;
}

class CompletedHistoryItem {
  CompletedHistoryItem({
    required this.id,
    required this.title,
    required this.isHabit,
    required this.completedDate,
    this.goalName,
    this.priority,
  });

  final String id;
  final String title;
  final bool isHabit;
  final String completedDate;
  final String? goalName;
  final TaskPriority? priority;
}
