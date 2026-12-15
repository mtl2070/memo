enum GoalDifficulty {
  easy('简单', 1.0),
  medium('中等', 1.5),
  hard('困难', 2.0);

  const GoalDifficulty(this.label, this.weight);
  final String label;
  final double weight;

  static GoalDifficulty fromString(String value) {
    return GoalDifficulty.values.firstWhere(
      (e) => e.name == value,
      orElse: () => GoalDifficulty.medium,
    );
  }
}

enum GoalStatus {
  notStarted('未开始'),
  inProgress('进行中'),
  completed('已完成'),
  abandoned('已放弃');

  const GoalStatus(this.label);
  final String label;

  static GoalStatus fromString(String value) {
    return GoalStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => GoalStatus.notStarted,
    );
  }
}

enum TaskPriority {
  high('高'),
  medium('中'),
  low('低');

  const TaskPriority(this.label);
  final String label;

  static TaskPriority fromString(String value) {
    return TaskPriority.values.firstWhere(
      (e) => e.name == value,
      orElse: () => TaskPriority.medium,
    );
  }
}

enum HabitType {
  daily('每日'),
  weekly('每周'),
  custom('自定义');

  const HabitType(this.label);
  final String label;

  static HabitType fromString(String value) {
    return HabitType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => HabitType.daily,
    );
  }
}
