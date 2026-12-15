import 'package:flutter/cupertino.dart'
    show
        CupertinoIcons,
        CupertinoAlertDialog,
        CupertinoDialogAction,
        showCupertinoDialog;
import 'package:flutter/material.dart';

import '../../models/day_plan.dart';
import '../../models/models.dart';
import '../../services/today_order_service.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_picker.dart';

Future<bool> confirmPlanChange(
  BuildContext context,
  String title,
  String detail,
  String action,
) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, true),
            isDestructiveAction: true,
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

// 取消返回 null，确认删除则返回移除该段后的列表。
Future<List<PlanBlock>?> editPlanBlock(
  BuildContext context, {
  required List<PlanBlock> blocks,
  required PlanBlock initial,
  Map<String, TodayItem>? items,
  Future<TodayItem?> Function()? onCreateTask,
  String? dayLabel,
  bool Function()? canSave,
}) => showModalBottomSheet<List<PlanBlock>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: false,
  builder: (context) => _BlockEditor(
    blocks: blocks,
    initial: initial,
    items: items,
    onCreateTask: onCreateTask,
    dayLabel: dayLabel,
    canSave: canSave,
  ),
);

class _BlockEditor extends StatefulWidget {
  const _BlockEditor({
    required this.blocks,
    required this.initial,
    required this.items,
    required this.onCreateTask,
    required this.dayLabel,
    required this.canSave,
  });
  final List<PlanBlock> blocks;
  final PlanBlock initial;
  final Map<String, TodayItem>? items;
  final Future<TodayItem?> Function()? onCreateTask;
  final String? dayLabel;
  final bool Function()? canSave;
  @override
  State<_BlockEditor> createState() => _BlockEditorState();
}

class _BlockEditorState extends State<_BlockEditor> {
  late final _name = TextEditingController(text: widget.initial.name);
  late int _start = widget.initial.start;
  late int _end = widget.initial.end;
  late final _keys = widget.initial.keys.toSet();
  final _created = <String, TodayItem>{};
  bool get _editing => widget.blocks.contains(widget.initial);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick(bool start) async {
    final current = start ? _start : _end;
    final picked = await showMemoTimePicker(
      context: context,
      helpText: start ? '开始时间' : '结束时间',
      initialTime: TimeOfDay(hour: (current ~/ 60) % 24, minute: current % 60),
    );
    if (!mounted || picked == null) return;
    final time = picked.hour * 60 + picked.minute;
    setState(() {
      _error = null;
      if (start) {
        final duration = _end - _start;
        _start = time;
        _end = (_start + (duration >= 15 ? duration : 60)).clamp(0, 1440);
      } else {
        _end = time == 0 ? 1440 : time;
      }
    });
  }

  bool _checkDate() {
    if (widget.canSave?.call() != false) return true;
    setState(() => _error = '已跨天，原日期的规划只能查看。请复制需要保留的内容。');
    return false;
  }

  Future<void> _addTask() async {
    if (!_checkDate()) return;
    FocusScope.of(context).unfocus();
    final item = await widget.onCreateTask!();
    if (item == null || !mounted) return;
    final key = TodayOrderService.itemKey(item);
    setState(() {
      _created[key] = item;
      _keys.add(key);
    });
  }

  void _save() {
    if (!_checkDate()) return;
    final next = PlanBlock(
      _start,
      _end,
      name: _name.text.trim(),
      keys: _keys.toList(),
    );
    final issue = next.issue(widget.blocks.where((b) => b != widget.initial));
    if (issue != null) {
      setState(() => _error = issue);
      return;
    }
    Navigator.pop(
      context,
      PlanBlock.replace(widget.blocks, widget.initial, next),
    );
  }

  Future<void> _delete() async {
    if (widget.initial.keys.isNotEmpty &&
        !await confirmPlanChange(
          context,
          '删除时间段？',
          '仅移除这段安排，原待办和打卡记录会保留。',
          '删除',
        )) {
      return;
    }
    if (mounted && _checkDate()) {
      Navigator.pop(
        context,
        PlanBlock.replace(widget.blocks, widget.initial, null),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = widget.items;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        [
                          _editing ? '编辑时间段' : '新建时间段',
                          ?widget.dayLabel,
                        ].join(' · '),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  TextButton(onPressed: _save, child: const Text('保存')),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                children: [
                  TextField(
                    controller: _name,
                    maxLines: 1,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(hintText: '时间段名称（选填）'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      for (final start in [true, false]) ...[
                        if (!start)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            child: Text('—'),
                          ),
                        Expanded(
                          child: Tooltip(
                            message: start ? '开始时间' : '结束时间',
                            child: FilledButton.tonal(
                              onPressed: () => _pick(start),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                              ),
                              child: Text(
                                planTime(start ? _start : _end),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      for (final minutes in [30, 60, 90, 120])
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            foregroundColor: _end - _start == minutes
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          onPressed: _start + minutes > 1440
                              ? null
                              : () => setState(() {
                                  _end = _start + minutes;
                                  _error = null;
                                }),
                          child: Text(
                            minutes == 30
                                ? '30 分钟'
                                : '${minutes == 90 ? '1.5' : minutes ~/ 60} 小时',
                          ),
                        ),
                    ],
                  ),
                  if (items != null) ...[
                    const Divider(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '关联事项',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (widget.onCreateTask != null)
                          MemoAppBar.action(
                            icon: CupertinoIcons.plus,
                            tooltip: '新建待办',
                            onPressed: _addTask,
                          ),
                      ],
                    ),
                    for (final entry in [
                      ..._created.entries.toList().reversed,
                      ...items.entries,
                    ])
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _keys.contains(entry.key),
                        title: Text(
                          entry.value.title,
                          style: entry.value.completed
                              ? const TextStyle(
                                  decoration: TextDecoration.lineThrough,
                                )
                              : null,
                        ),
                        subtitle:
                            entry.value.goalName == null && !entry.value.isHabit
                            ? null
                            : Text(
                                [
                                  if (entry.value.isHabit) '习惯',
                                  ?entry.value.goalName,
                                ].join(' · '),
                              ),
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            _keys.add(entry.key);
                          } else {
                            _keys.remove(entry.key);
                          }
                        }),
                      ),
                  ],
                  if (_editing)
                    TextButton(
                      onPressed: _delete,
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                      child: const Text('删除时间段'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
