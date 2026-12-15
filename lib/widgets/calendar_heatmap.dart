import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class CalendarHeatmap extends StatelessWidget {
  const CalendarHeatmap({
    super.key,
    required this.year,
    required this.month,
    required this.counts,
    this.taskCount,
    this.habitCount,
    required this.onPreviousMonth,
    required this.onNextMonth,
  });

  final int year;
  final int month;
  final Map<String, int> counts;
  final int? taskCount;
  final int? habitCount;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;

  static const _weekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final monthLabel = DateFormat('yyyy年M月').format(DateTime(year, month));
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    final firstWeekday = DateTime(year, month, 1).weekday;
    final leadingEmpty = firstWeekday - 1;
    final maxCount = counts.values.fold<int>(0, (a, b) => a > b ? a : b);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: onPreviousMonth,
                  tooltip: '上个月',
                  icon: Icon(
                    CupertinoIcons.chevron_left,
                    color: colors.primary,
                    size: 19,
                  ),
                ),
                Expanded(
                  child: Text(
                    monthLabel,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  onPressed: onNextMonth,
                  tooltip: '下个月',
                  icon: Icon(
                    CupertinoIcons.chevron_right,
                    color: colors.primary,
                    size: 19,
                  ),
                ),
              ],
            ),
            if (taskCount != null && habitCount != null)
              Text(
                '待办 $taskCount 项 · 习惯打卡 $habitCount 次 · 活跃 ${counts.length} 天',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            Row(
              children: _weekdayLabels
                  .map(
                    (label) => Expanded(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 8),
            GridView.builder(
              padding: EdgeInsets.zero,
              primary: false,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisExtent: MediaQuery.textScalerOf(context).scale(32),
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
              ),
              itemCount: leadingEmpty + daysInMonth,
              itemBuilder: (context, index) {
                if (index < leadingEmpty) return const SizedBox.shrink();
                final day = index - leadingEmpty + 1;
                final dateKey =
                    '$year-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
                final count = counts[dateKey] ?? 0;
                return _DayCell(day: day, count: count, maxCount: maxCount);
              },
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('少', style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(width: 6),
                ...List.generate(4, (i) {
                  return Container(
                    width: 14,
                    height: 14,
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: _colorForCount(colors, i, 3),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  );
                }),
                const SizedBox(width: 6),
                Text('多', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static Color _colorForCount(ColorScheme colors, int count, int maxCount) {
    if (count == 0) return colors.surfaceContainer;
    final ratio = maxCount <= 1 ? 1.0 : count / maxCount;
    if (ratio <= 0.34) {
      return Color.lerp(colors.primaryContainer, colors.primary, 0.15)!;
    }
    if (ratio <= 0.67) {
      return Color.lerp(colors.primaryContainer, colors.primary, 0.43)!;
    }
    return colors.primary;
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.count,
    required this.maxCount,
  });

  final int day;
  final int count;
  final int maxCount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = CalendarHeatmap._colorForCount(colors, count, maxCount);
    return Tooltip(
      message: count == 0 ? '$day 日：无完成' : '$day 日：完成 $count 项',
      child: Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$day',
            style: TextStyle(
              fontSize: 13,
              color: count == 0
                  ? colors.onSurfaceVariant
                  : color == colors.primary
                  ? colors.onPrimary
                  : colors.onSurface,
              fontWeight: count > 0 ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
      ),
    );
  }
}
