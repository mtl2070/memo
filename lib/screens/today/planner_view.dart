import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui_feedback.dart';
import '../../models/day_plan.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../repositories/plan_repository.dart';
import '../../services/today_order_service.dart';
import '../../utils/date_utils.dart';
import '../../widgets/memo_app_bar.dart';
import '../tasks/tasks_screen.dart';
import 'plan_block_editor.dart';
import 'plan_templates_screen.dart';
import 'plan_timeline.dart';
import 'today_viewport.dart';

final planRepositoryProvider = Provider(
  (ref) => PlanRepository(ref.watch(databaseProvider)),
);

typedef _Board = ({List<PlanBlock> blocks, Map<String, TodayItem> items});
typedef _PlanDay = ({String date, String today});

final _boardProvider = FutureProvider.autoDispose.family<_Board, _PlanDay>((
  ref,
  day,
) async {
  ref.watch(restoredDataProvider);
  final repo = ref.watch(planRepositoryProvider);
  // 任务、习惯变更都会刷新今日摘要。其他日期也联动刷新，但不为每个浏览过的日期常驻一份摘要。
  final summary = ref.watch(todaySummaryProvider(day.today).future);
  final date = day.date;
  if (date.compareTo(day.today) < 0) {
    final blocks = await repo.loadSavedDay(date);
    final assigned = {for (final block in blocks) ...block.keys};
    final saved = await repo.historicalItems(date, assigned);
    return (
      blocks: blocks,
      items: {for (final item in saved) TodayOrderService.itemKey(item): item},
    );
  }
  final available = date == day.today
      ? (await summary).items
      : await ref.watch(todayServiceProvider).getTodayItems(date);
  final blocks = await repo.loadDay(date);
  final assigned = {for (final b in blocks) ...b.keys};
  final items = {
    for (final item in available) TodayOrderService.itemKey(item): item,
  };
  if (date == day.today && assigned.any((key) => !items.containsKey(key))) {
    for (final item in await repo.completedOn(date)) {
      final key = TodayOrderService.itemKey(item);
      if (assigned.contains(key)) items[key] = item;
    }
  }
  final missing = assigned.difference(items.keys.toSet());
  if (missing.isNotEmpty) {
    for (final item in await repo.completedBefore(date, missing)) {
      items[TodayOrderService.itemKey(item)] = item;
    }
  }
  return (blocks: blocks, items: items);
});

class PlannerView extends ConsumerStatefulWidget {
  const PlannerView({
    super.key,
    required this.date,
    required this.today,
    required this.clock,
    required this.dateBar,
    required this.viewSwitch,
    required this.onCompleted,
  });
  final String date;
  final String today;
  final DateTime Function() clock;
  final Widget Function(VoidCallback onNow) dateBar;
  final Widget viewSwitch;
  final Future<void> Function(TodayItem, bool) onCompleted;

  @override
  ConsumerState<PlannerView> createState() => _PlannerViewState();
}

class _PlannerViewState extends ConsumerState<PlannerView>
    with WidgetsBindingObserver {
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _expanded = false;
  bool _busy = false;
  double get _topInset =>
      TodayViewport.height + (_expanded ? TodayViewport.trayHeight : 0);
  int _now = 0;
  Timer? _clock;
  // TodayScreen 以选中日期为 key。提前打开的明天跨到今天时，保留同一天的编辑窗口。
  AutoDisposeFutureProvider<_Board> get _provider =>
      _boardProvider((date: widget.date, today: widget.today));
  bool get _isToday => widget.date == widget.today;
  bool get _past => widget.date.compareTo(widget.today) < 0;
  String get _actualDate => DateUtilsHelper.todayString(widget.clock());
  bool get _canEdit =>
      mounted && !_past && widget.date.compareTo(_actualDate) >= 0;
  String get _dayLabel =>
      DateUtilsHelper.formatDisplay(widget.date, omitCurrentYear: true);
  int get _startMinute => _isToday ? _now : 8 * 60;
  static const _focusFraction = 0.28;
  ({double offset, int minute})? _lastJump;
  double get _visibleHeight =>
      (_scroll.position.viewportDimension -
              _topInset -
              MediaQuery.paddingOf(context).bottom)
          .clamp(0.0, double.infinity);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setClock();
  }

  void _setClock() {
    _clock?.cancel();
    if (!_isToday) return;
    final now = widget.clock();
    _now = now.hour * 60 + now.minute;
    _clock = Timer(
      Duration(seconds: 60 - now.second),
      () => setState(_setClock),
    );
  }

  @override
  void didUpdateWidget(PlannerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.today != widget.today) {
      _setClock();
      if (_isToday) _showTime(_now);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_setClock);
  }

  @override
  void dispose() {
    _clock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  void _showTime(int minute) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final offset = PlanTimeline.y(minute) - _visibleHeight * _focusFraction;
      _scroll.jumpTo(offset.clamp(0, _scroll.position.maxScrollExtent));
      _lastJump = (offset: _scroll.offset, minute: minute);
    });
  }

  PlanBlock? _suggestBlock(List<PlanBlock> blocks) {
    if (!_scroll.hasClients) return PlanBlock.nextFree(blocks, _startMinute);
    final offset = _scroll.offset;
    final visible = _visibleHeight;
    // 刚定位时沿用定位点，尤其是零点和午夜附近，滚动后改用屏幕上的时间。
    final jump = _lastJump;
    final minute = jump != null && jump.offset == offset
        ? jump.minute
        : PlanTimeline.minuteAt(offset + visible * _focusFraction);
    return PlanBlock.nearView(
      blocks,
      minute,
      PlanTimeline.minuteAt(offset + visible),
    );
  }

  void _hint(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(List<PlanBlock> blocks, {int? reveal}) async {
    if (!_canEdit || _busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(planRepositoryProvider).saveDay(widget.date, blocks);
      if (!mounted) return;
      ref.invalidate(_provider);
      await ref.read(_provider.future);
      if (mounted && reveal != null) _showTime(reveal);
    } catch (error) {
      if (mounted) showOperationError(context, action: '保存规划', error: error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _templates(_Board board) async {
    if (!_canEdit) return;
    final repo = ref.read(planRepositoryProvider);
    final label = _dayLabel;
    final next = await Navigator.push<List<PlanBlock>>(
      context,
      MaterialPageRoute(
        builder: (_) => PlanTemplatesScreen(
          repo: repo,
          blocks: board.blocks,
          dayLabel: label,
          canApply: () => _canEdit,
        ),
      ),
    );
    if (!_canEdit) return;
    if (next != null) {
      await _save(next, reveal: next.isEmpty ? _startMinute : next.first.start);
    } else {
      // 刚给选中日期指定了模板时，仅未排过的日期会首次套用。
      ref.invalidate(_provider);
    }
  }

  Future<void> _edit(
    _Board board, {
    PlanBlock? block,
    int? at,
    String? key,
  }) async {
    if (!_canEdit || _busy) return;
    var initial =
        block ??
        (at == null
            ? _suggestBlock(board.blocks)
            : PlanBlock.freeAt(board.blocks, at));
    if (initial == null) {
      _hint('这里没有可用的 15 分钟空档');
      return;
    }
    if (key != null) initial = initial.withKeys([key]);
    final next = await editPlanBlock(
      context,
      blocks: board.blocks,
      initial: initial,
      items: {
        for (final entry in board.items.entries)
          if (!entry.value.completedEarly || initial.keys.contains(entry.key))
            entry.key: entry.value,
      },
      onCreateTask: _createTask,
      dayLabel: _dayLabel,
      canSave: () => _canEdit,
    );
    if (next == null || !_canEdit) return;
    final added = next.where((b) => !board.blocks.contains(b)).firstOrNull;
    await _save(next, reveal: added?.start);
  }

  Future<TodayItem?> _createTask() async {
    if (!_canEdit) return null;
    TodayItem? created;
    await showTaskForm(
      context,
      ref,
      planDate: widget.date,
      onCreated: (item) => created = item,
    );
    return created;
  }

  void _drop(_Board board, String key, int minute) {
    if (!board.items.containsKey(key)) return;
    final old = board.blocks
        .where((b) => b.start <= minute && minute < b.end)
        .firstOrNull;
    final slot = old ?? PlanBlock.freeAt(board.blocks, minute ~/ 15 * 15);
    if (slot == null) {
      _hint('这里没有可用的 15 分钟空档');
      return;
    }
    if (slot.keys.contains(key)) return;
    _save(
      PlanBlock.replace(board.blocks, old, slot.withKeys([...slot.keys, key])),
    );
  }

  void _changeTime(_Board board, PlanBlock old, PlanBlock next) {
    final error = next.issue(board.blocks.where((b) => b != old));
    if (error != null) {
      _hint(error);
      return;
    }
    _save(PlanBlock.replace(board.blocks, old, next));
  }

  Future<void> _complete(TodayItem item) async {
    if (mounted &&
        _isToday &&
        !item.completedEarly &&
        widget.date == _actualDate) {
      await widget.onCompleted(item, !item.completed);
    }
  }

  Future<void> _removeEarly(PlanBlock block, TodayItem item) async {
    if (!_canEdit || _busy || !item.completedEarly) return;
    final key = TodayOrderService.itemKey(item);
    final only = block.keys.length == 1;
    if (!await confirmPlanChange(
          context,
          '移除「${item.title}」的安排？',
          only
              ? '将移除$_dayLabel ${block.range} 的时间段，完成记录保留。'
              : '只移除这项关联，其他安排和完成记录保留。',
          '移除',
        ) ||
        !_canEdit) {
      return;
    }
    final board = ref.read(_provider).valueOrNull;
    if (board == null || board.items[key]?.completedEarly != true) return;
    final current = board.blocks
        .where(
          (b) =>
              b.start == block.start &&
              b.end == block.end &&
              b.keys.contains(key),
        )
        .firstOrNull;
    if (current == null) return;
    final remaining = current.keys.where((k) => k != key).toList();
    await _save(
      PlanBlock.replace(
        board.blocks,
        current,
        remaining.isEmpty ? null : current.withKeys(remaining),
      ),
    );
  }

  void _checklist(PlanBlock block) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          // 底部弹层有独立的路由，跨天后也要刷新所选日期的勾选权限。
          ref.watch(dayRevisionProvider);
          if (!mounted) {
            return const SafeArea(
              child: ListTile(title: Text('日期已切换，请重新打开清单')),
            );
          }
          final items = ref.watch(_provider).valueOrNull?.items;
          if (items == null) return const SizedBox.shrink();
          return SafeArea(
            top: false,
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(block.name.isEmpty ? block.range : block.name),
                  subtitle: block.name.isEmpty ? null : Text(block.range),
                ),
                for (final key in block.keys)
                  if (items[key] case final item? when item.completedEarly)
                    ListTile(
                      title: Text(
                        item.title,
                        style: const TextStyle(
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                      trailing: _past
                          ? null
                          : RemovePlanItemButton(
                              item: item,
                              onPressed: () {
                                Navigator.pop(context);
                                _removeEarly(block, item);
                              },
                            ),
                    )
                  else if (items[key] case final item?)
                    CheckboxListTile(
                      title: Text(item.title),
                      subtitle: item.goalName == null
                          ? null
                          : Text(item.goalName!),
                      value: item.completed,
                      onChanged: _isToday ? (_) => _complete(item) : null,
                    ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_provider);
    final board = state.valueOrNull;
    final enabled = board != null && !_busy && !_past;
    final assigned = {
      if (board != null)
        for (final b in board.blocks) ...b.keys,
    };
    final free = [
      if (board != null && !_past)
        for (final entry in board.items.entries)
          if (!entry.value.completed && !assigned.contains(entry.key)) entry,
    ];
    if (free.isEmpty) _expanded = false;
    final colors = Theme.of(context).colorScheme;
    return TodayViewport(
      dateBar: widget.dateBar(() => setState(() => _showTime(_now))),
      leading: free.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(left: 8),
              child: IconButton(
                tooltip: '未安排（${free.length} 项）',
                onPressed: () => setState(() => _expanded = !_expanded),
                isSelected: _expanded,
                style: IconButton.styleFrom(
                  foregroundColor: _expanded
                      ? colors.primary
                      : colors.onSurfaceVariant,
                  backgroundColor: _expanded ? colors.primaryContainer : null,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: Badge.count(
                  count: free.length,
                  backgroundColor: colors.primary,
                  textColor: colors.onPrimary,
                  child: const Icon(Icons.inbox_outlined, size: 24),
                ),
              ),
            ),
      viewSwitch: widget.viewSwitch,
      actions: _past
          ? [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Text(
                  '仅查看',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ]
          : [
              MemoAppBar.action(
                tooltip: '时间模板',
                onPressed: enabled ? () => _templates(board) : null,
                icon: CupertinoIcons.square_on_square,
              ),
              MemoAppBar.action(
                tooltip: '新建时间段',
                onPressed: enabled ? () => _edit(board) : null,
                icon: Icons.add_rounded,
              ),
            ],
      tray: _expanded && board != null ? _tray(board, free) : null,
      child: state.whenStable(
        onRetry: () {
          if (_isToday) ref.invalidate(todaySummaryProvider(widget.today));
          ref.invalidate(_provider);
        },
        data: (board) => PlanTimeline(
          controller: _scroll,
          topInset: _topInset,
          now: _isToday ? _now : null,
          readOnly: _past,
          blocks: board.blocks,
          items: board.items,
          onReady: () => _showTime(
            !_isToday && board.blocks.isNotEmpty
                ? board.blocks.first.start
                : _startMinute,
          ),
          onAdd: (minute) => _edit(board, at: minute),
          onEdit: (b) => _edit(board, block: b),
          onDrop: (key, minute) => _drop(board, key, minute),
          onChange: (a, b) => _changeTime(board, a, b),
          onChecklist: _checklist,
          onComplete: _isToday ? _complete : null,
          onRemoveEarly: _past ? null : _removeEarly,
        ),
      ),
    );
  }

  Widget _tray(_Board board, List<MapEntry<String, TodayItem>> free) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, bounds) {
        final width = ((bounds.maxWidth - 40) / 2).clamp(116.0, 240.0);
        return ListView.separated(
          key: const ValueKey('plan-inbox'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          itemCount: free.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final entry = free[index];
            final item = entry.value;
            final label = [if (item.isHabit) '习惯', ?item.goalName].join(' · ');
            return LongPressDraggable<String>(
              key: ValueKey(entry.key),
              data: entry.key,
              dragAnchorStrategy: pointerDragAnchorStrategy,
              feedback: Material(
                elevation: 3,
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 190),
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              child: Material(
                color: colors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colors.outlineVariant, width: .6),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _edit(board, key: entry.key),
                  child: SizedBox(
                    width: width,
                    child: Row(
                      children: [
                        const SizedBox(width: 6),
                        Icon(
                          Icons.drag_indicator_rounded,
                          size: 19,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                child: Text(
                                  item.title,
                                  style: theme.textTheme.titleSmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (label.isNotEmpty &&
                                  MediaQuery.textScalerOf(context).scale(14) <=
                                      15)
                                Text(
                                  label,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
