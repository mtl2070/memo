import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/ui_feedback.dart';
import '../../providers/providers.dart';
import '../../repositories/trash_repository.dart';
import '../../utils/date_utils.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';

class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trashAsync = ref.watch(trashItemsProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const retention = '删除后保留 ${AppConstants.trashRetentionDays} 天';

    return Scaffold(
      appBar: const MemoAppBar(title: Text('回收站')),
      body: MemoRefreshIndicator(
        action: '刷新回收站',
        onRefresh: () => ref.refresh(trashItemsProvider.future),
        child: trashAsync.whenStable(
          keepDataOnError: true,
          onRetry: () => ref.invalidate(trashItemsProvider),
          data: (items) {
            if (items.isEmpty) {
              return const MemoRefreshBody(
                child: EmptyState(
                  icon: CupertinoIcons.trash,
                  title: '回收站为空',
                  subtitle: retention,
                ),
              );
            }

            return ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                MediaQuery.paddingOf(context).bottom + 16,
              ),
              itemCount: items.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Text(retention, style: theme.textTheme.bodySmall),
                  );
                }
                final item = items[index - 1];
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                    leading: Icon(
                      _iconFor(item.type),
                      color: colors.primary,
                      size: 21,
                    ),
                    title: Text(item.title),
                    subtitle: Text(
                      '${_typeLabel(item.type)} · ${DateUtilsHelper.formatDateTime(item.deletedAt)} 删除',
                    ),
                    trailing: PopupMenuButton<String>(
                      tooltip: '管理${item.title}',
                      icon: Icon(
                        CupertinoIcons.ellipsis,
                        color: colors.primary,
                      ),
                      onSelected: (action) =>
                          _handleAction(context, ref, item, action),
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'restore',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              CupertinoIcons.arrow_uturn_left,
                              size: 19,
                            ),
                            title: Text('恢复'),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            iconColor: colors.error,
                            textColor: colors.error,
                            leading: const Icon(CupertinoIcons.trash, size: 19),
                            title: const Text('永久删除'),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  IconData _iconFor(String type) {
    return switch (type) {
      'goal' => CupertinoIcons.flag,
      'habit' => CupertinoIcons.repeat,
      _ => CupertinoIcons.checkmark_circle,
    };
  }

  String _typeLabel(String type) {
    return switch (type) {
      'goal' => '目标',
      'habit' => '习惯',
      _ => '待办',
    };
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    TrashItem item,
    String action,
  ) async {
    final repo = ref.read(trashRepositoryProvider);
    if (action == 'restore') {
      final container = ProviderScope.containerOf(context, listen: false);
      try {
        await repo.restore(item.type, item.id);
        refreshTaskContainer(container, habitChanged: item.type != 'task');
        if (item.type == 'task') {
          Future.microtask(
            container.read(notificationServiceProvider).rescheduleAll,
          );
        }
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('已恢复')));
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('恢复失败: $error')));
        }
      }
      return;
    }

    final consequence = switch (item.type) {
      'goal' => '关联的阶段、习惯和打卡记录也会删除，无法恢复。',
      'habit' => '该习惯的打卡记录也会删除，无法恢复。',
      _ => '删除后无法恢复。',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('永久删除${_typeLabel(item.type)}？'),
        content: Text('「${item.title}」\n$consequence'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await repo.permanentlyDelete(item.type, item.id);
      refreshTaskContainer(container, habitChanged: true);
    } catch (error) {
      if (context.mounted) {
        showOperationError(context, action: '删除', error: error);
      }
    }
  }
}
