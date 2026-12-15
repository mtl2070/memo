import 'package:flutter/material.dart';

import '../core/enums.dart';

class DifficultyChart extends StatelessWidget {
  const DifficultyChart({super.key, required this.distribution});

  final Map<GoalDifficulty, int> distribution;

  @override
  Widget build(BuildContext context) {
    final total = distribution.values.fold<int>(0, (a, b) => a + b);
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('目标难度分布', style: theme.textTheme.titleMedium),
            if (total == 0)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('暂无目标数据', style: theme.textTheme.bodySmall),
              )
            else
              for (final difficulty in GoalDifficulty.values)
                _bar(context, difficulty, total),
          ],
        ),
      ),
    );
  }

  Widget _bar(BuildContext context, GoalDifficulty difficulty, int total) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final count = distribution[difficulty] ?? 0;
    final ratio = count / total;
    final percent = '${(ratio * 100).round()}%';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Text(difficulty.label, style: theme.textTheme.bodyMedium),
          const SizedBox(width: 12),
          Expanded(
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 7,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: colors.surfaceContainer,
              color: colors.primary,
              stopIndicatorRadius: 0,
              trackGap: 0,
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 90,
            child: FittedBox(
              alignment: Alignment.centerRight,
              fit: BoxFit.scaleDown,
              child: Text(
                '$count · $percent',
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
