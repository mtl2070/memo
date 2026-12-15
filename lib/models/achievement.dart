class AchievementBadge {
  AchievementBadge({
    required this.id,
    required this.title,
    required this.description,
    required this.unlocked,
    required this.icon,
  });

  final String id;
  final String title;
  final String description;
  final bool unlocked;
  final String icon;
}

class StreakInfo {
  StreakInfo({
    required this.currentStreak,
    required this.longestStreak,
    required this.badges,
  });

  final int currentStreak;
  final int longestStreak;
  final List<AchievementBadge> badges;
}
