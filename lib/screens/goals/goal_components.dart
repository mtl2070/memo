import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../../core/enums.dart';
import '../../models/models.dart';
import '../../utils/date_utils.dart';
import '../../widgets/memo_picker.dart';

String goalDates(Goal goal) {
  String display(String date) =>
      DateUtilsHelper.formatDisplay(date, omitCurrentYear: true);
  final start = goal.startDate;
  final target = goal.targetDate;
  final today = DateUtilsHelper.todayString();
  final active =
      goal.status == GoalStatus.inProgress ||
      goal.status == GoalStatus.notStarted;
  final parts = [
    if (start != null) '${display(start)}开始',
    if (target != null) '预计${display(target)}完成',
    if (active && target != null && today.compareTo(target) > 0)
      '已过预计日期，习惯不再排入今日',
  ];
  return parts.join(' · ');
}

const _weekdayNames = '一二三四五六日';

String habitFrequency(HabitTask habit) {
  if (habit.type == HabitType.daily) return '每日';
  return '每周${habit.weekdays.map((d) => _weekdayNames[d - 1]).join('、')}';
}

typedef HabitDraft = ({String title, HabitType type, List<int> weekdays});
typedef PhaseDraft = ({String name, String? start, String? end});

class GoalSummary extends StatelessWidget {
  const GoalSummary({
    super.key,
    required this.goal,
    required this.progress,
    required this.phaseCount,
    required this.completedPhaseCount,
    required this.habitCount,
    this.onTap,
    this.onFinish,
  });

  final Goal goal;
  final double progress;
  final int phaseCount;
  final int completedPhaseCount;
  final int habitCount;
  final VoidCallback? onTap;
  final VoidCallback? onFinish;

  String _countdown() {
    if (goal.status == GoalStatus.completed ||
        goal.status == GoalStatus.abandoned) {
      return '';
    }
    // 按本地日历日期计算，避免夏令时让相邻两天不足 24 小时。
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    int? daysUntil(String? value) {
      final date = value == null ? null : DateTime.tryParse(value);
      if (date == null) return null;
      return DateTime.utc(
        date.year,
        date.month,
        date.day,
      ).difference(today).inDays;
    }

    final start = daysUntil(goal.startDate);
    if (start != null && start > 0) return '$start 天后开始';
    final left = daysUntil(goal.targetDate);
    if (left == null) return '';
    if (left == 0) return '今天截止';
    return left < 0 ? '已逾期 ${-left} 天' : '剩余 $left 天';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;
    final compact = onTap != null;
    final dates = compact ? _countdown() : goalDates(goal);
    final details = [
      if (!compact ||
          goal.status != GoalStatus.inProgress ||
          (phaseCount == 0 && habitCount == 0))
        goal.status.label,
      if (!compact) goal.difficulty.label,
      if (phaseCount > 0)
        '阶段 $completedPhaseCount/$phaseCount'
      else if (habitCount > 0)
        '近 7 天打卡率',
      if (!compact && habitCount > 0) '$habitCount 个习惯',
    ];
    final percent = '${progress.toStringAsFixed(0)}%';

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      goal.name,
                      style: compact ? text.titleMedium : text.titleLarge,
                      maxLines: compact ? 2 : null,
                      overflow: compact ? TextOverflow.ellipsis : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    percent,
                    style: (compact ? text.titleMedium : text.titleLarge)
                        ?.copyWith(color: colors.primary),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: progress / 100,
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
                backgroundColor: colors.surfaceContainerHighest,
                semanticsLabel: phaseCount > 0
                    ? '阶段完成率'
                    : habitCount > 0
                    ? '近 7 天打卡率'
                    : '目标进度',
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: compact
                    ? WrapAlignment.spaceBetween
                    : WrapAlignment.start,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(details.join(' · '), style: text.bodySmall),
                  if (dates.isNotEmpty) Text(dates, style: text.bodySmall),
                ],
              ),
              if (!compact && goal.description.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  goal.description,
                  style: text.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (onFinish != null) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  icon: const Icon(CupertinoIcons.checkmark_circle, size: 19),
                  label: const Text('标记目标已完成'),
                  onPressed: onFinish,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class GoalDateTile extends StatelessWidget {
  const GoalDateTile({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final ValueChanged<String?> onChanged;

  Future<void> _pick(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final initial = value == null ? DateTime.now() : DateTime.parse(value!);
    final date = await showMemoDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(initial.year < 2020 ? initial.year : 2020),
      lastDate: DateTime(initial.year > 2100 ? initial.year : 2100, 12, 31),
      helpText: label,
    );
    if (context.mounted && date != null) {
      onChanged(DateUtilsHelper.todayString(date));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      title: Wrap(
        spacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(label),
          Text(
            DateUtilsHelper.formatDisplay(value),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: value == null
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.primary,
            ),
          ),
        ],
      ),
      onTap: () => _pick(context),
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      horizontalTitleGap: 0,
      trailing: value == null
          ? const SizedBox(
              width: 48,
              child: Icon(CupertinoIcons.calendar, size: 19),
            )
          : IconButton(
              icon: const Icon(CupertinoIcons.xmark_circle, size: 19),
              tooltip: '清除$label',
              onPressed: () => onChanged(null),
            ),
    );
  }
}

class GoalSegments<T extends Object> extends StatelessWidget {
  const GoalSegments({
    super.key,
    required this.value,
    required this.labels,
    required this.onChanged,
  });

  final T value;
  final Map<T, String> labels;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CupertinoSlidingSegmentedControl<T>(
      groupValue: value,
      backgroundColor: theme.colorScheme.surfaceContainer,
      onValueChanged: (next) {
        if (next != null) onChanged(next);
      },
      children: {
        for (final entry in labels.entries)
          entry.key: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              entry.value,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: value == entry.key
                    ? FontWeight.w600
                    : FontWeight.normal,
              ),
            ),
          ),
      },
    );
  }
}

class _EditorSheet extends StatelessWidget {
  const _EditorSheet({
    required this.title,
    required this.editing,
    required this.onSubmit,
    required this.formKey,
    required this.fields,
  });

  final String title;
  final bool editing;
  final VoidCallback? onSubmit;
  final GlobalKey<FormState> formKey;
  final List<Widget> fields;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Form(
            key: formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    Expanded(
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: onSubmit,
                      child: Text(editing ? '保存' : '添加'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ...fields,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HabitEditor extends StatefulWidget {
  const HabitEditor({super.key, this.original});

  final HabitTask? original;

  @override
  State<HabitEditor> createState() => _HabitEditorState();
}

class _HabitEditorState extends State<HabitEditor> {
  late final _controller = TextEditingController(text: widget.original?.title);
  late HabitType _type = widget.original?.type ?? HabitType.daily;
  late final _weekdays =
      widget.original?.weekdays.toSet() ?? {DateTime.now().weekday};
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop<HabitDraft>(context, (
      title: _controller.text.trim(),
      type: _type,
      weekdays: _type == HabitType.daily
          ? const [1, 2, 3, 4, 5, 6, 7]
          : (_weekdays.toList()..sort()),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.original != null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return _EditorSheet(
      title: editing ? '编辑习惯' : '添加习惯',
      editing: editing,
      onSubmit: _submit,
      formKey: _form,
      fields: [
        TextFormField(
          controller: _controller,
          autofocus: !editing,
          decoration: const InputDecoration(hintText: '习惯名称'),
          validator: (text) =>
              text == null || text.trim().isEmpty ? '请输入习惯名称' : null,
        ),
        const SizedBox(height: 16),
        GoalSegments<bool>(
          value: _type == HabitType.daily,
          labels: const {true: '每日', false: '按星期'},
          onChanged: (daily) => setState(() {
            _type = daily ? HabitType.daily : HabitType.weekly;
          }),
        ),
        if (_type != HabitType.daily) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              for (var day = 1; day <= 7; day++)
                Expanded(
                  child: Semantics(
                    selected: _weekdays.contains(day),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: EdgeInsets.zero,
                        foregroundColor: _weekdays.contains(day)
                            ? colors.onPrimary
                            : colors.onSurface,
                        backgroundColor: _weekdays.contains(day)
                            ? colors.primary
                            : null,
                      ),
                      onPressed: () => setState(() {
                        if (!_weekdays.contains(day)) {
                          _weekdays.add(day);
                        } else if (_weekdays.length > 1) {
                          _weekdays.remove(day);
                        }
                      }),
                      child: Text(
                        _weekdayNames[day - 1],
                        semanticsLabel: '周${_weekdayNames[day - 1]}',
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (editing) ...[
          const SizedBox(height: 12),
          Text('新排期从今天生效，历史打卡保留。', style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}

class PhaseEditor extends StatefulWidget {
  const PhaseEditor({super.key, this.original});

  final Phase? original;

  @override
  State<PhaseEditor> createState() => _PhaseEditorState();
}

class _PhaseEditorState extends State<PhaseEditor> {
  late final _controller = TextEditingController(text: widget.original?.name);
  late String? _start = widget.original?.startDate;
  late String? _end = widget.original?.endDate;
  final _form = GlobalKey<FormState>();
  bool get _invalid =>
      _start != null && _end != null && _start!.compareTo(_end!) > 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop<PhaseDraft>(context, (
      name: _controller.text.trim(),
      start: _start,
      end: _end,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.original != null;
    return _EditorSheet(
      title: editing ? '编辑阶段' : '添加阶段',
      editing: editing,
      formKey: _form,
      onSubmit: _invalid ? null : _submit,
      fields: [
        TextFormField(
          controller: _controller,
          autofocus: !editing,
          decoration: const InputDecoration(hintText: '阶段名称'),
          validator: (text) =>
              text == null || text.trim().isEmpty ? '请输入阶段名称' : null,
        ),
        const SizedBox(height: 8),
        GoalDateTile(
          label: '开始日期',
          value: _start,
          onChanged: (date) => setState(() => _start = date),
        ),
        const Divider(indent: 16),
        GoalDateTile(
          label: '截止日期',
          value: _end,
          onChanged: (date) => setState(() => _end = date),
        ),
        if (_invalid)
          Text(
            '截止日期不能早于开始日期',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
