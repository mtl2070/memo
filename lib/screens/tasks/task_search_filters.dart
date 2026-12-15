import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../core/enums.dart';
import '../../repositories/task_search_repository.dart';
import '../../utils/date_utils.dart';
import '../../widgets/memo_picker.dart';

String periodLabel(SearchPeriod period) {
  final from = DateUtilsHelper.todayString(period.start);
  final to = DateUtilsHelper.todayString(period.end);
  return from == to ? from : '$from 至 $to';
}

class TaskSearchFilters extends StatefulWidget {
  const TaskSearchFilters({
    super.key,
    required this.options,
    required this.initial,
  });
  final SearchOptions options;
  final SearchFilters initial;

  @override
  State<TaskSearchFilters> createState() => _TaskSearchFiltersState();
}

class _TaskSearchFiltersState extends State<TaskSearchFilters> {
  late SearchGoal? _goal = widget.options.goals
      .where((goal) => goal.id == widget.initial.goal?.id)
      .firstOrNull;
  late TaskPriority? _priority = widget.initial.priority;
  late String? _tag = widget.options.tags.contains(widget.initial.tag)
      ? widget.initial.tag
      : null;
  late SearchDate _field = widget.initial.period?.field ?? SearchDate.created;
  late DateTime? _from = widget.initial.period?.start;
  late DateTime? _to = widget.initial.period?.end;

  Future<void> _chooseDate({required bool from}) async {
    final picked = await showMemoDatePicker(
      context: context,
      helpText: '${_field.label} · ${from ? '从' : '至'}',
      initialDate: (from ? _from : _to) ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
    );
    if (picked == null || !mounted) return;
    // A single selection searches that day, including both endpoints.
    setState(() {
      if (from || _from == null) _from = picked;
      if (!from || _to == null) _to = picked;
    });
  }

  Widget _select<T>(
    String label,
    T? value,
    List<T> options,
    String Function(T) name,
    ValueChanged<T?> change, {
    bool optional = true,
  }) => DropdownButtonHideUnderline(
    child: DropdownButton<T>(
      value: value,
      isExpanded: true,
      borderRadius: BorderRadius.circular(16),
      icon: const Icon(CupertinoIcons.chevron_up_chevron_down, size: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      selectedItemBuilder: (context) => [
        for (final choice in [if (optional) null, ...options])
          Row(
            children: [
              Text(label),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  choice == null ? '不限' : name(choice),
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
      ],
      items: [
        if (optional) DropdownMenuItem<T>(child: const Text('不限')),
        for (final item in options)
          DropdownMenuItem<T>(
            value: item,
            child: Text(name(item), overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (next) => setState(() => change(next)),
    ),
  );

  Widget _date({required bool from}) {
    final value = from ? _from : _to;
    return ListTile(
      minTileHeight: 48,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(from ? '从' : '至'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value == null ? '不限' : DateUtilsHelper.todayString(value),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          const Icon(CupertinoIcons.calendar, size: 16),
        ],
      ),
      onTap: () => _chooseDate(from: from),
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    final theme = Theme.of(context);
    final invalid = _from != null && _from!.isAfter(_to!);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('筛选', style: theme.textTheme.titleLarge)),
              TextButton(
                onPressed: () => Navigator.pop(context, const SearchFilters()),
                child: const Text('清空筛选'),
              ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  _select(
                    '目标',
                    _goal,
                    options.goals,
                    (g) => g.name,
                    (g) => _goal = g,
                  ),
                  _select('标签', _tag, options.tags, (t) => t, (t) => _tag = t),
                  _select(
                    '优先级',
                    _priority,
                    TaskPriority.values,
                    (p) => p.label,
                    (p) => _priority = p,
                  ),
                  const Divider(height: 16),
                  _select(
                    '日期类型',
                    _field,
                    SearchDate.values,
                    (field) => field.label,
                    (field) => _field = field!,
                    optional: false,
                  ),
                  _date(from: true),
                  _date(from: false),
                  if (_from != null)
                    TextButton(
                      onPressed: () => setState(() => _from = _to = null),
                      child: const Text('清除日期范围'),
                    ),
                ],
              ),
            ),
          ),
          if (invalid)
            Semantics(
              liveRegion: true,
              child: Text(
                '结束日期不能早于开始日期',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: invalid
                ? null
                : () => Navigator.pop(
                    context,
                    SearchFilters(
                      tag: _tag,
                      goal: _goal,
                      priority: _priority,
                      period: _from == null
                          ? null
                          : (field: _field, start: _from!, end: _to!),
                    ),
                  ),
            child: const Text('应用筛选'),
          ),
        ],
      ),
    );
  }
}
