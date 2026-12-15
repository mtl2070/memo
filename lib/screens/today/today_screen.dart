import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/enums.dart';
import '../../core/ui_feedback.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../tasks/future_tasks_screen.dart';
import '../tasks/task_search_screen.dart';
import '../tasks/task_times_dialog.dart';
import '../tasks/tasks_screen.dart';
import '../../screens/today/completed_screen.dart';
import '../../services/today_order_service.dart';
import '../../utils/date_utils.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/memo_add_button.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';
import '../../widgets/swipe_actions.dart';
import 'plan_date_bar.dart';
import 'planner_view.dart';
import 'today_viewport.dart';

class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key, this.clock = DateTime.now});

  final DateTime Function() clock;

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen>
    with WidgetsBindingObserver {
  late final ValueNotifier<String> _date;
  String get _today => _date.value;
  // 只有规划能选日期。未指定时跟随本地日期跨天。
  String? _planDate;
  Timer? _midnightTimer;
  bool _planning = false;
  bool _openedPlanner = false;
  List<TodayItem>? _orderedItems;
  List<TodayItem>? _providerItems;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _date = ValueNotifier(DateUtilsHelper.todayString(widget.clock()));
    _scheduleMidnightRefresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _midnightTimer?.cancel();
    _date.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshDateIfNeeded();
      _scheduleMidnightRefresh();
      scheduleNotificationsRefresh(ref);
    }
  }

  void _scheduleMidnightRefresh() {
    _midnightTimer?.cancel();
    final now = widget.clock();
    final nextDay = DateTime(now.year, now.month, now.day + 1);
    _midnightTimer = Timer(
      nextDay.difference(now) + const Duration(seconds: 1),
      () {
        _refreshDateIfNeeded();
        scheduleNotificationsRefresh(ref);
        _scheduleMidnightRefresh();
      },
    );
  }

  void _refreshDateIfNeeded() {
    final current = DateUtilsHelper.todayString(widget.clock());
    if (current == _today || !mounted) return;
    refreshCalendarDay(ref, DateTime.parse(_today), DateTime.parse(current));
    setState(() {
      _date.value = current;
      if (_planDate == current) _planDate = null;
      _openedPlanner = _planning;
      _orderedItems = null;
      _providerItems = null;
    });
  }

  void _syncOrderedItems(List<TodayItem> fromProvider) {
    if (identical(_providerItems, fromProvider)) return;
    _providerItems = fromProvider;
    _orderedItems = List<TodayItem>.of(fromProvider);
  }

  Future<void> _refresh() async {
    _refreshDateIfNeeded();
    await Future.wait<Object>([
      ref.refresh(todaySummaryProvider(_today).future),
      ref.refresh(futureTasksProvider(_today).future),
    ]);
  }

  Future<void> _saveOrder(List<TodayItem> items, TodayItem moved) async {
    try {
      await ref.read(todayServiceProvider).saveItemOrder(items, moved);
    } catch (error) {
      if (mounted) {
        ref.invalidate(todaySummaryProvider(_today));
        showOperationError(context, action: '保存排序', error: error);
      }
    }
  }

  void _onReorderItem(int oldIndex, int newIndex) {
    final items = _orderedItems;
    if (items == null) return;
    final target = TodayOrderService.dragTarget(items, oldIndex, newIndex);
    if (target == oldIndex) return;

    final item = items[oldIndex];
    setState(() {
      items.removeAt(oldIndex);
      items.insert(target, item);
    });
    unawaited(_saveOrder(List.of(items), item));
  }

  void _showCompleted() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const CompletedScreen()));
  }

  void _showFuture() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ValueListenableBuilder<String>(
          valueListenable: _date,
          builder: (_, date, __) => FutureTasksScreen(today: date),
        ),
      ),
    );
  }

  void _showSearch() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const TaskSearchScreen()));
  }

  Widget _dateBar() => MemoAppBar(
    automaticallyImplyLeading: false,
    title: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(DateUtilsHelper.formatMonthDay(_today)),
    ),
    actions: [
      MemoAppBar.action(
        icon: CupertinoIcons.search,
        tooltip: '搜索与筛选',
        onPressed: _showSearch,
      ),
    ],
  );

  Widget _planDateBar(VoidCallback onNow, int futureCount) => PlanDateBar(
    today: _today,
    date: _planDate ?? _today,
    onDateChanged: (date) => setState(() {
      _planDate = date == _today ? null : date;
    }),
    onNow: onNow,
    actions: [
      (CupertinoIcons.search, '搜索与筛选', _showSearch),
      (CupertinoIcons.checkmark_circle, '已完成', _showCompleted),
      if (futureCount > 0)
        (CupertinoIcons.calendar, '未来待办（$futureCount 项）', _showFuture),
    ],
  );

  Widget _switch() {
    final theme = Theme.of(context);
    Widget segment(bool plan, String label, IconData icon) => Tooltip(
      message: label,
      child: SizedBox(
        width: 52,
        height: 32,
        child: Icon(
          icon,
          size: 22,
          color: plan == _planning
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    return CupertinoSlidingSegmentedControl<bool>(
      groupValue: _planning,
      onValueChanged: (value) {
        if (value == null || value == _planning) return;
        setState(() {
          _planning = value;
          _openedPlanner = true;
        });
      },
      children: {
        false: segment(false, '待办', Icons.checklist_rounded),
        true: segment(true, '规划', Icons.view_agenda_outlined),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final summaryAsync = ref.watch(todaySummaryProvider(_today));
    final summary = summaryAsync.valueOrNull;
    final futureCount =
        ref.watch(futureTasksProvider(_today)).valueOrNull?.length ?? 0;
    return Scaffold(
      floatingActionButton: _planning
          ? null
          : MemoAddButton(
              heroTag: 'today_fab',
              onPressed: () => showTaskForm(context, ref),
              tooltip: '新建待办',
            ),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _planning ? 1 : 0,
          sizing: StackFit.expand,
          children: [
            TickerMode(
              enabled: !_planning,
              child: TodayViewport(
                key: ValueKey(_today),
                dateBar: _dateBar(),
                leading: summary == null || summary.total == 0
                    ? MemoAppBar.action(
                        icon: CupertinoIcons.checkmark_circle,
                        tooltip: '已完成',
                        onPressed: _showCompleted,
                      )
                    : _TodayProgress(
                        completed: summary.completed,
                        total: summary.total,
                        onTap: _showCompleted,
                      ),
                viewSwitch: _switch(),
                actions: [
                  if (futureCount > 0)
                    MemoAppBar.action(
                      icon: CupertinoIcons.calendar,
                      tooltip: '未来待办（$futureCount 项）',
                      onPressed: _showFuture,
                    ),
                ],
                child: MemoRefreshIndicator(
                  action: '刷新待办',
                  edgeOffset: TodayViewport.height,
                  onRefresh: _refresh,
                  child: _taskList(summaryAsync),
                ),
              ),
            ),
            // 首次切到规划才读取模板；之后两边各自保留滚动位置和展开程度。
            if (_openedPlanner)
              TickerMode(
                enabled: _planning,
                child: PlannerView(
                  key: ValueKey(_planDate ?? _today),
                  date: _planDate ?? _today,
                  today: _today,
                  clock: widget.clock,
                  dateBar: (onNow) => _planDateBar(onNow, futureCount),
                  viewSwitch: _switch(),
                  onCompleted: _setItemCompleted,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _taskList(AsyncValue<TodaySummary> summaryAsync) {
    return summaryAsync.whenStable(
      keepDataOnError: true,
      onRetry: () {
        _refreshDateIfNeeded();
        ref.invalidate(todaySummaryProvider(_today));
        ref.invalidate(futureTasksProvider(_today));
      },
      data: (data) {
        _syncOrderedItems(data.items);
        final items = _orderedItems!;
        final completed = data.completed;
        final total = data.total;

        final allDone = total > 0 && completed == total;
        final descriptions = [for (final item in items) _describe(item)];
        final counts = <String, int>{};
        for (final description in descriptions) {
          counts.update(description, (value) => value + 1, ifAbsent: () => 1);
        }
        return CustomScrollView(
          key: PageStorageKey('today-list-$_today'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            const SliverToBoxAdapter(
              child: SizedBox(height: TodayViewport.height + 8),
            ),
            if (items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: allDone
                      ? CupertinoIcons.checkmark_circle
                      : CupertinoIcons.calendar,
                  title: allDone ? '今日已完成' : '暂无待办',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  88 + MediaQuery.paddingOf(context).bottom,
                ),
                sliver: SliverReorderableList(
                  onReorderItem: _onReorderItem,
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final base = descriptions[index];
                    final label = counts[base]! > 1
                        ? '$base，列表第${index + 1}项'
                        : base;
                    return _TodayItemCard(
                      key: ValueKey(TodayOrderService.itemKey(item)),
                      item: item,
                      index: index,
                      label: label,
                      actions: item.isHabit
                          ? const []
                          : taskRowActions(context, ref, item.id, label),
                      isLast: index == items.length - 1,
                      onCompletedChanged: (completed) =>
                          _setItemCompleted(item, completed),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  String _describe(TodayItem item) {
    return [
      '${item.isHabit ? '习惯' : '待办'}「${item.title}」',
      if (item.goalName case final goal?) '目标 $goal',
      if (item.dueDate case final due?)
        '${DateUtilsHelper.formatDisplay(due)} 截止',
      ...item.tags,
    ].join('，');
  }

  Future<void> _setItemCompleted(TodayItem item, bool completed) async {
    final actionDate = DateUtilsHelper.todayString();
    try {
      if (item.isHabit) {
        await ref
            .read(habitRepositoryProvider)
            .setCompletion(item.id, actionDate, completed);
      } else {
        await ref.read(taskRepositoryProvider).setCompleted(item.id, completed);
      }
      if (completed) {
        await ref.read(todayServiceProvider).clearItemOrder(item);
      }
      if (!mounted) return;
      refreshAfterTaskChangeDeferred(ref, habitChanged: item.isHabit);
      scheduleNotificationsRefresh(ref);
    } catch (error) {
      if (mounted) {
        showOperationError(context, action: '更新完成状态', error: error);
      }
    }
  }
}

class _TodayProgress extends StatelessWidget {
  const _TodayProgress({
    required this.completed,
    required this.total,
    required this.onTap,
  });
  final int completed;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = completed == total;
    final color = done ? theme.colorScheme.tertiary : theme.colorScheme.primary;
    final reduce =
        MediaQuery.disableAnimationsOf(context) ||
        View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;
    return Tooltip(
      message: '已完成',
      excludeFromSemantics: true,
      child: Semantics(
        label: '已完成 $completed 项，共 $total 项',
        button: true,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 2),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 21,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: completed / total),
                      curve: Curves.easeOutCubic,
                      duration: reduce
                          ? Duration.zero
                          : const Duration(milliseconds: 240),
                      builder: (_, progress, _) => done && progress >= 1
                          ? Icon(
                              CupertinoIcons.checkmark_circle_fill,
                              size: 21,
                              color: color,
                            )
                          : CircularProgressIndicator(
                              value: progress,
                              strokeWidth: 3.2,
                              color: color,
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHighest,
                            ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$completed/$total',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: done ? color : null,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TodayItemCard extends ConsumerWidget {
  const _TodayItemCard({
    required super.key,
    required this.item,
    required this.index,
    required this.label,
    required this.actions,
    required this.isLast,
    required this.onCompletedChanged,
  });

  final TodayItem item;
  final int index;
  final String label;
  final List<RowAction> actions;
  final bool isLast;
  final ValueChanged<bool> onCompletedChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final Color? statusColor;
    final Color? cardColor;
    if (item.isOverdue) {
      statusColor = theme.colorScheme.error;
      cardColor = Color.alphaBlend(
        statusColor.withValues(alpha: 0.085),
        theme.colorScheme.surfaceContainerLow,
      );
    } else if (item.isDueToday) {
      statusColor = theme.brightness == Brightness.light
          ? const Color(0xFF765700)
          : Colors.amber.shade300;
      cardColor = Color.alphaBlend(
        Colors.amber.withValues(alpha: 0.13),
        theme.colorScheme.surfaceContainerLow,
      );
    } else {
      statusColor = null;
      cardColor = null;
    }
    return Card(
      color: cardColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: index == 0 ? const Radius.circular(18) : Radius.zero,
          bottom: isLast ? const Radius.circular(18) : Radius.zero,
        ),
      ),
      child: SwipeActions(
        label: label,
        actions: actions,
        onTap: item.isHabit
            ? null
            : () => showTaskTimes(
                context,
                taskId: item.id,
                ref: ref,
                title: item.title,
                createdAt: item.createdAt,
                updatedAt: item.updatedAt,
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: ReorderableDelayedDragStartListener(
                    index: index,
                    child: ListTile(
                      horizontalTitleGap: 10,
                      minLeadingWidth: 18,
                      minTileHeight: 54,
                      minVerticalPadding: 10,
                      contentPadding: const EdgeInsets.only(left: 16),
                      leading: _marker(theme.colorScheme),
                      title: Text(
                        item.title,
                        style: item.completed
                            ? const TextStyle(
                                decoration: TextDecoration.lineThrough,
                                color: Colors.grey,
                              )
                            : TextStyle(color: statusColor),
                        semanticsLabel: item.isOverdue
                            ? '${item.title}，已逾期'
                            : item.isDueToday
                            ? '${item.title}，今日截止'
                            : null,
                      ),
                      subtitle: _subtitle(item),
                    ),
                  ),
                ),
                Checkbox(
                  value: item.completed,
                  semanticLabel: item.isHabit ? '打卡$label' : '完成$label',
                  onChanged: (completed) {
                    if (completed != null) {
                      onCompletedChanged(completed);
                    }
                  },
                ),
                const SizedBox(width: 6),
              ],
            ),
            if (!isLast) const Divider(height: .6, thickness: .6, indent: 44),
          ],
        ),
      ),
    );
  }

  Widget _marker(ColorScheme colors) {
    final (icon, tone, size) = item.isHabit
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
    return SizedBox(
      width: 18,
      child: Icon(
        icon,
        size: size,
        color: tone,
        semanticLabel: item.isHabit
            ? '习惯'
            : item.priority == null
            ? null
            : '${item.priority!.label}优先级',
      ),
    );
  }

  Widget? _subtitle(TodayItem item) {
    final details = [
      if (item.goalName != null) item.goalName!,
      if (item.dueDate case final date?)
        DateUtilsHelper.formatDisplay(date, omitCurrentYear: true),
      ...item.tags,
    ];
    return details.isEmpty
        ? null
        : Text(details.join(' · '), style: const TextStyle(fontSize: 12));
  }
}
