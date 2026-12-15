import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../../utils/date_utils.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';

typedef _Row = Map<String, Object?>;

final focusDaysProvider = FutureProvider.autoDispose<List<_Row>>((ref) {
  ref.watch(dayRevisionProvider);
  ref.watch(restoredDataProvider);
  return ref.watch(focusStoreProvider).days();
});

final _records = FutureProvider.autoDispose.family<List<_Row>, String>((
  ref,
  day,
) {
  // 每次汇总重读只联动一次，避免开始和结束时各查一次明细。
  ref.watch(focusDaysProvider.future);
  return ref.watch(focusStoreProvider).records(day);
});

class FocusHistoryScreen extends ConsumerWidget {
  const FocusHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final daysAsync = ref.watch(focusDaysProvider);
    return Scaffold(
      appBar: const MemoAppBar(title: Text('专注记录')),
      body: MemoRefreshIndicator(
        action: '刷新专注记录',
        onRefresh: () async {
          // 按需加载的明细由汇总联动刷新，只等待已加载的日期。
          await Future.wait([
            ref.refresh(focusDaysProvider.future),
            for (final row in daysAsync.valueOrNull ?? const <_Row>[])
              if (row['day'] case final String day
                  when ref.exists(_records(day)))
                ref.read(_records(day).future),
          ]);
        },
        child: daysAsync.whenStable(
          keepDataOnError: true,
          onRetry: () => ref.invalidate(focusDaysProvider),
          data: (rows) {
            if (rows.isEmpty) {
              return const MemoRefreshBody(
                child: EmptyState(icon: CupertinoIcons.timer, title: '暂无专注记录'),
              );
            }
            int sum(String field) =>
                rows.fold<int>(0, (v, r) => v + (r[field] as int? ?? 0));
            final now = DateTime.now();
            final days = [
              for (var i = 6; i >= 0; i--)
                DateTime(now.year, now.month, now.day - i),
            ];
            final daily = {
              for (final r in rows) r['day']: r['minutes'] as int? ?? 0,
            };
            final minutes = [
              for (final d in days) daily[DateUtilsHelper.todayString(d)] ?? 0,
            ];
            final peak = minutes.fold(1, (int a, int b) => a > b ? a : b);
            final total = minutes.fold(0, (int a, int b) => a + b);
            return ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('近 7 天', style: theme.textTheme.bodySmall),
                          const SizedBox(height: 2),
                          Text(
                            '$total 分钟',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (final (i, date) in days.indexed)
                                Expanded(
                                  child: Column(
                                    children: [
                                      FittedBox(
                                        child: Text(
                                          '${minutes[i]}',
                                          style: theme.textTheme.labelMedium,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Container(
                                        height: 4 + 72 * minutes[i] / peak,
                                        width: 22,
                                        decoration: BoxDecoration(
                                          color: minutes[i] == 0
                                              ? theme
                                                    .colorScheme
                                                    .surfaceContainerHighest
                                              : (i == 6
                                                    ? theme.colorScheme.primary
                                                    : theme.colorScheme.primary
                                                          .withValues(
                                                            alpha: .5,
                                                          )),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      FittedBox(
                                        child: Text(
                                          i == 6
                                              ? '今天'
                                              : '${date.month}/${date.day}',
                                          style: theme.textTheme.labelSmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          Text(
                            '累计 ${sum("rounds")} 轮 · ${sum("minutes")} 分钟 · 中断 ${sum("stops")} 次',
                            style: theme.textTheme.titleSmall,
                          ),
                          if (sum('unknown') > 0)
                            Text(
                              '旧版 ${sum("unknown")} 轮未记录时长',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  );
                }
                final row = rows[index - 1];
                final day = row['day'] as String?;
                if (day == null) {
                  return ListTile(
                    title: const Text('旧版累计 · 日期未知'),
                    trailing: Text('${row["rounds"]} 轮'),
                  );
                }
                return Card(
                  child: ExpansionTile(
                    key: PageStorageKey(day),
                    shape: const Border(),
                    title: Text(DateUtilsHelper.formatDisplay(day)),
                    subtitle: Text(
                      [
                        '${row["rounds"]} 轮',
                        if (row['minutes'] != null) '${row["minutes"]} 分钟',
                        if (row['stops'] != 0) '中断 ${row["stops"]} 次',
                      ].join(' · '),
                    ),
                    children: [_DayRecords(day)],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _DayRecords extends ConsumerWidget {
  const _DayRecords(this.day);
  final String day;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(_records(day))
        .whenStable(
          keepDataOnError: true,
          onRetry: () => ref.invalidate(_records(day)),
          data: (rows) {
            final goals = <String, int>{};
            final items = <(String, int), ({String name, int count})>{};
            for (final row in rows) {
              if (row['interrupted'] == 1 || row['minutes'] == null) continue;
              final goal = row['goal_name'] as String?;
              if (goal != null) {
                goals.update(
                  goal,
                  (n) => n + (row['minutes'] as int),
                  ifAbsent: () => row['minutes'] as int,
                );
              }
              final id = row['subject_id'] as String?;
              if (id != null) {
                final key = (id, row['is_habit'] as int);
                items[key] = (
                  name: row['subject_title'] as String? ?? '未命名事项',
                  count: (items[key]?.count ?? 0) + 1,
                );
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (goals.isNotEmpty || items.values.any((e) => e.count > 1))
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      [
                        for (final e in goals.entries) '${e.key} ${e.value} 分钟',
                        for (final e in items.values.where((e) => e.count > 1))
                          '${e.name} ${e.count} 轮',
                      ].join(' · '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                for (final row in rows)
                  if (row['ended_at'] == null)
                    ListTile(
                      title: Text('旧版记录 · ${row["rounds"]} 轮'),
                      subtitle: const Text('未记录时长'),
                    )
                  else
                    ListTile(
                      leading: Icon(
                        row['interrupted'] == 1
                            ? CupertinoIcons.stop_circle
                            : CupertinoIcons.checkmark_circle,
                      ),
                      title: Text(row['subject_title'] as String? ?? '自由专注'),
                      subtitle: Text(
                        [
                          '${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(row["ended_at"] as int)).format(context)} 结束',
                          if (row['goal_name'] != null)
                            row['goal_name'] as String,
                          if (row['is_habit'] == 1) '习惯',
                        ].join(' · '),
                      ),
                      trailing: Text(
                        '${row["interrupted"] == 1 ? "中断 · " : ""}${row["minutes"] == 0 ? "<1" : row["minutes"]} 分钟',
                      ),
                    ),
              ],
            );
          },
        );
  }
}
