import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/enums.dart';
import '../../core/ui_feedback.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/completed_service.dart';
import '../../utils/date_utils.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';
import '../../widgets/swipe_actions.dart';
import '../tasks/tasks_screen.dart';

final _historyPage = FutureProvider.autoDispose
    .family<Map<String, List<CompletedHistoryItem>>, int>((ref, index) async {
      final service = ref.watch(completedServiceProvider);
      // 新首页成功返回后再更新后续页。加载中或失败时保留整份旧记录。
      ref.watch(completedHistoryProvider.select((value) => value.valueOrNull));
      return service.getGroupedByDate(
        limit: CompletedService.pageSize,
        offset: index * CompletedService.pageSize,
      );
    });

class CompletedScreen extends ConsumerStatefulWidget {
  const CompletedScreen({super.key});

  @override
  ConsumerState<CompletedScreen> createState() => _CompletedScreenState();
}

class _CompletedScreenState extends ConsumerState<CompletedScreen> {
  int _requestedPages = 1;

  Future<void> _refresh() async {
    final firstPage = ref.refresh(completedHistoryProvider.future);
    await firstPage;
    // 新增或撤销记录可能改变每一页的边界，手动刷新后从最新页重新分页。
    if (mounted && _requestedPages > 1) setState(() => _requestedPages = 1);
  }

  @override
  Widget build(BuildContext context) {
    final historyAsync = ref.watch(completedHistoryProvider);

    return Scaffold(
      appBar: const MemoAppBar(title: Text('已完成')),
      body: MemoRefreshIndicator(
        action: '刷新已完成记录',
        onRefresh: _refresh,
        child: historyAsync.whenStable(
          keepDataOnError: true,
          onRetry: () => ref.invalidate(completedHistoryProvider),
          data: (grouped) {
            if (grouped.isEmpty) {
              return const MemoRefreshBody(
                child: EmptyState(icon: CupertinoIcons.tray, title: '暂无完成记录'),
              );
            }

            final records = {
              for (final entry in grouped.entries) entry.key: [...entry.value],
            };
            int count(Map<String, List<CompletedHistoryItem>> page) =>
                page.values.fold(0, (sum, day) => sum + day.length);
            var more = count(grouped) == CompletedService.pageSize;
            Widget? footer;
            for (var page = 1; page < _requestedPages && more; page++) {
              final provider = _historyPage(page);
              final next = ref.watch(provider);
              if (next.hasError || !next.hasValue || next.isLoading) {
                footer = next.hasError
                    ? TextButton(
                        onPressed: () => ref.invalidate(provider),
                        child: const Text('加载失败，重试'),
                      )
                    : const Center(child: CircularProgressIndicator());
                break;
              }
              for (final entry in next.requireValue.entries) {
                records.putIfAbsent(entry.key, () => []).addAll(entry.value);
              }
              more = count(next.requireValue) == CompletedService.pageSize;
            }
            if (more) {
              footer ??= TextButton.icon(
                onPressed: () => setState(() => _requestedPages++),
                icon: const Icon(CupertinoIcons.chevron_down, size: 16),
                label: const Text('加载更早记录'),
              );
            }
            final sections = records.entries.toList();

            return ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: sections.length + (footer == null ? 0 : 1),
              itemBuilder: (context, index) {
                if (index == sections.length) return footer;
                final entry = sections[index];
                final date = entry.key;
                final items = entry.value;
                final dateLabel = date.isEmpty
                    ? '完成日期未知'
                    : DateUtilsHelper.formatDisplay(
                        date,
                        omitCurrentYear: true,
                      );
                final labels = [
                  for (final item in items)
                    [
                      item.title,
                      item.isHabit ? '习惯' : '待办',
                      ?item.goalName,
                    ].join(' · '),
                ];
                final counts = <String, int>{};
                for (final label in labels) {
                  counts.update(label, (n) => n + 1, ifAbsent: () => 1);
                }
                final seen = <String, int>{};
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        4,
                        index == 0 ? 0 : 20,
                        4,
                        8,
                      ),
                      child: Semantics(
                        header: true,
                        child: Text(
                          dateLabel,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      margin: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final (i, item) in items.indexed) ...[
                            if (i > 0) const Divider(indent: 50),
                            _CompletedRow(
                              key: ValueKey(
                                'history-${item.isHabit}-${item.id}-$date',
                              ),
                              item: item,
                              dateLabel: dateLabel,
                              ordinal: counts[labels[i]]! > 1
                                  ? seen.update(
                                      labels[i],
                                      (n) => n + 1,
                                      ifAbsent: () => 1,
                                    )
                                  : null,
                              onRestore: () => _restoreItem(context, ref, item),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _restoreItem(
    BuildContext context,
    WidgetRef ref,
    CompletedHistoryItem item,
  ) async {
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      if (item.isHabit) {
        await ref
            .read(habitRepositoryProvider)
            .setCompletion(item.id, item.completedDate, false);
      } else {
        await ref.read(taskRepositoryProvider).setCompleted(item.id, false);
      }
      refreshTaskContainer(container, habitChanged: item.isHabit);
      if (item.isHabit && context.mounted) {
        final messenger = ScaffoldMessenger.of(context);
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '已撤销「${item.title}」${DateUtilsHelper.formatDisplay(item.completedDate)}的打卡',
              ),
              action: SnackBarAction(
                label: '恢复打卡',
                onPressed: () async {
                  try {
                    await container
                        .read(habitRepositoryProvider)
                        .setCompletion(item.id, item.completedDate, true);
                    refreshTaskContainer(container, habitChanged: true);
                  } catch (_) {
                    if (messenger.mounted) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('恢复失败，可在目标详情中补签')),
                      );
                    }
                  }
                },
              ),
            ),
          );
      }
      if (!item.isHabit) {
        Future.microtask(
          container.read(notificationServiceProvider).rescheduleAll,
        );
      }
    } catch (error) {
      if (context.mounted) {
        showOperationError(
          context,
          action: item.isHabit ? '撤销打卡' : '恢复待办',
          error: error,
        );
      }
    }
  }
}

class _CompletedRow extends ConsumerWidget {
  const _CompletedRow({
    required super.key,
    required this.item,
    required this.dateLabel,
    required this.ordinal,
    required this.onRestore,
  });

  final CompletedHistoryItem item;
  final String dateLabel;
  final int? ordinal;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kind = item.isHabit ? '习惯' : '待办';
    final details = [
      kind,
      ?item.goalName,
      if (ordinal != null) '同名第 $ordinal 项',
    ].join(' · ');
    final record = '「${item.title}」，$details，$dateLabel';
    final restore = item.isHabit ? '撤销本次打卡' : '恢复为未完成';
    final colors = Theme.of(context).colorScheme;
    final (icon, color, size) = item.isHabit
        ? (CupertinoIcons.repeat, colors.primary, 18.0)
        : switch (item.priority) {
            TaskPriority.high => (
              CupertinoIcons.chevron_up,
              colors.error,
              16.0,
            ),
            TaskPriority.low => (
              CupertinoIcons.chevron_down,
              colors.onSurfaceVariant,
              16.0,
            ),
            _ => (CupertinoIcons.circle_fill, colors.outline, 6.0),
          };
    return SwipeActions(
      label: record,
      actions: [
        RowAction(
          label: restore,
          semanticLabel: '$restore，$record',
          icon: CupertinoIcons.arrow_uturn_left,
          onPressed: onRestore,
        ),
        if (!item.isHabit) ...taskRowActions(context, ref, item.id, record),
      ],
      child: ListTile(
        leading: SizedBox(
          width: 22,
          child: Icon(
            icon,
            size: size,
            color: color,
            semanticLabel: item.priority == null
                ? null
                : '${item.priority!.label}优先级',
          ),
        ),
        title: Text(item.title),
        subtitle: Text(details),
      ),
    );
  }
}
