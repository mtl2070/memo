import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/achievement.dart';

class AchievementPanel extends StatelessWidget {
  const AchievementPanel({super.key, required this.streakInfo});

  final StreakInfo streakInfo;

  @override
  Widget build(BuildContext context) {
    final unlocked = streakInfo.badges.where((b) => b.unlocked).length;
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text('成就与连续打卡', style: theme.textTheme.titleMedium),
                Text(
                  '已解锁 $unlocked/${streakInfo.badges.length}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Tooltip(
              message: '完成待办或习惯打卡计为活跃，移入回收站的记录不计入天数。已解锁徽章保留。',
              child: Row(
                children: [
                  _streak(theme, '当前连续', streakInfo.currentStreak),
                  const SizedBox(width: 16),
                  _streak(theme, '最长连续', streakInfo.longestStreak),
                ],
              ),
            ),
            const Divider(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final badge in streakInfo.badges) _badge(theme, badge),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _streak(ThemeData theme, String label, int days) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('$days 天', style: theme.textTheme.titleLarge),
          ),
        ],
      ),
    );
  }

  Widget _badge(ThemeData theme, AchievementBadge badge) {
    final colors = theme.colorScheme;
    final color = badge.unlocked ? colors.primary : colors.onSurfaceVariant;
    return Tooltip(
      message: badge.description,
      child: Container(
        decoration: BoxDecoration(
          color: badge.unlocked
              ? colors.primaryContainer
              : colors.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              badge.unlocked
                  ? CupertinoIcons.checkmark_seal
                  : CupertinoIcons.lock,
              semanticLabel: badge.unlocked ? '已解锁' : '未解锁',
              size: 16,
              color: color,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                badge.title,
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
