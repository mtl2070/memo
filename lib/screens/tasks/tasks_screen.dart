import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/enums.dart';
import '../../core/ui_feedback.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../utils/date_utils.dart';
import '../../widgets/memo_picker.dart';
import '../../widgets/swipe_actions.dart';

List<RowAction> taskRowActions(
  BuildContext context,
  WidgetRef ref,
  String id,
  String object,
) => [
  RowAction(
    label: '编辑',
    semanticLabel: '编辑$object',
    icon: CupertinoIcons.pencil,
    onPressed: () => editTaskById(context, ref, id),
  ),
  RowAction(
    label: '移至回收站',
    semanticLabel: '将$object移至回收站',
    icon: CupertinoIcons.trash,
    destructive: true,
    onPressed: () => trashTaskById(context, ref, id),
  ),
];

Future<void> showTaskForm(
  BuildContext context,
  WidgetRef ref, {
  Task? task,
  String? initialGoalId,
  String? planDate,
  ValueChanged<TodayItem>? onCreated,
}) async {
  final created = await showModalBottomSheet<TodayItem>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    builder: (_) => _TaskFormSheet(
      task: task,
      initialGoalId: initialGoalId,
      planDate: task == null ? planDate : null,
    ),
  );
  if (created != null && context.mounted) onCreated?.call(created);
}

Future<void> _withTask(
  BuildContext context,
  WidgetRef ref,
  String id,
  Future<void> Function(Task) action,
) async {
  try {
    final task = await ref.read(taskRepositoryProvider).getTaskById(id);
    if (!context.mounted) return;
    if (task == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这条待办已移除')));
      refreshAfterTaskChangeDeferred(ref);
      return;
    }
    await action(task);
  } catch (error) {
    if (context.mounted) {
      showOperationError(context, action: '读取待办', error: error);
    }
  }
}

Future<void> editTaskById(BuildContext context, WidgetRef ref, String id) =>
    _withTask(
      context,
      ref,
      id,
      (task) => showTaskForm(context, ref, task: task),
    );

Future<void> trashTaskById(BuildContext context, WidgetRef ref, String id) =>
    _withTask(context, ref, id, (task) => moveTaskToTrash(context, ref, task));

Future<void> moveTaskToTrash(
  BuildContext context,
  WidgetRef ref,
  Task task,
) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await container.read(taskRepositoryProvider).deleteTask(task.id);
    refreshTaskContainer(container);
    Future.microtask(container.read(notificationServiceProvider).rescheduleAll);
  } catch (error) {
    if (context.mounted) {
      showOperationError(context, action: '移至回收站', error: error);
    }
    return;
  }

  if (!messenger.mounted) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text('「${task.title}」已移至回收站'),
      action: SnackBarAction(
        label: '撤销',
        onPressed: () async {
          try {
            await container
                .read(trashRepositoryProvider)
                .restore('task', task.id);
            refreshTaskContainer(container);
            Future.microtask(
              container.read(notificationServiceProvider).rescheduleAll,
            );
          } catch (_) {
            if (messenger.mounted) {
              messenger.showSnackBar(
                SnackBar(content: Text('未能恢复「${task.title}」，可在回收站重试')),
              );
            }
          }
        },
      ),
    ),
  );
}

final _taskGoalProvider = FutureProvider.autoDispose.family<Goal?, String>(
  (ref, id) => ref.watch(goalRepositoryProvider).getGoalById(id),
);

class TaskGoalName extends ConsumerWidget {
  const TaskGoalName({super.key, required this.goalId});

  final String? goalId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = goalId;
    if (id == null) return const Text('未关联');
    return ref
        .watch(_taskGoalProvider(id))
        .when(
          loading: () => const Text('正在读取目标…'),
          error: (_, _) => const Text('无法读取目标，已保留关联'),
          data: (goal) => Text(goal?.name ?? '原目标不可用，已保留关联'),
        );
  }
}

final _goalOptionsProvider = FutureProvider.autoDispose<List<Goal>>(
  (ref) => ref.watch(goalRepositoryProvider).getAllGoals(),
);

class _GoalPicker extends ConsumerWidget {
  const _GoalPicker(this.selectedId);

  final String? selectedId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('所属目标', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Flexible(
            child: ref
                .watch(_goalOptionsProvider)
                .whenStable(
                  onRetry: () => ref.invalidate(_goalOptionsProvider),
                  data: (goals) {
                    if (goals.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('暂无可选目标'),
                      );
                    }
                    return ListView.builder(
                      shrinkWrap: true,
                      itemCount: goals.length,
                      itemBuilder: (context, index) {
                        final goal = goals[index];
                        final selected = goal.id == selectedId;
                        return ListTile(
                          selected: selected,
                          title: Text(goal.name),
                          subtitle: Text(goal.status.label),
                          trailing: selected
                              ? const Icon(CupertinoIcons.checkmark)
                              : null,
                          onTap: () => Navigator.pop(context, goal.id),
                        );
                      },
                    );
                  },
                ),
          ),
        ],
      ),
    );
  }
}

enum _Field {
  start('开始日期', CupertinoIcons.calendar),
  due('截止日期', CupertinoIcons.alarm),
  goal('所属目标', CupertinoIcons.scope),
  priority('优先级', CupertinoIcons.flag),
  tags('标签', CupertinoIcons.tag),
  notes('备注', CupertinoIcons.doc_text);

  const _Field(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _TaskFormSheet extends ConsumerStatefulWidget {
  const _TaskFormSheet({this.task, this.initialGoalId, this.planDate});

  final Task? task;
  final String? initialGoalId;
  final String? planDate;

  @override
  ConsumerState<_TaskFormSheet> createState() => _TaskFormSheetState();
}

class _TaskFormSheetState extends ConsumerState<_TaskFormSheet> {
  final _titleFocus = FocusNode();
  final _optionsScroll = ScrollController();
  _Field? _expanded;
  late final TextEditingController _titleController;
  late final TextEditingController _tagController;
  late final TextEditingController _descriptionController;
  late TaskPriority _priority;
  String? _goalId;
  String? _startDate;
  String? _dueDate;
  var _saving = false;
  String? _validationError;
  String? _saveError;

  bool get _isEditing => widget.task != null;
  bool get _invalidDates =>
      _startDate != null &&
      _dueDate != null &&
      _startDate!.compareTo(_dueDate!) > 0;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.task?.title ?? '');
    _tagController = TextEditingController(
      text: widget.task?.tags.join(', ') ?? '',
    );
    _descriptionController = TextEditingController(
      text: widget.task?.description,
    );
    _priority = widget.task?.priority ?? TaskPriority.medium;
    _goalId = _isEditing ? widget.task!.goalId : widget.initialGoalId;
    _startDate = widget.task?.startDate ?? widget.planDate;
    _dueDate = widget.task?.dueDate;
  }

  @override
  void dispose() {
    _titleFocus.dispose();
    _optionsScroll.dispose();
    _titleController.dispose();
    _tagController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _chooseGoal() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _GoalPicker(_goalId),
    );
    // Dismissing the picker must also preserve an unavailable goal.
    if (mounted && id != null) setState(() => _goalId = id);
  }

  Future<void> _chooseDate(_Field field) async {
    final start = field == _Field.start;
    final value = (start ? _startDate : _dueDate) ?? widget.planDate;
    final initial = value == null ? DateTime.now() : DateTime.parse(value);
    final picked = await showMemoDatePicker(
      context: context,
      helpText: field.label,
      initialDate: initial,
      firstDate: DateTime(initial.year < 2020 ? initial.year : 2020),
      lastDate: start && widget.planDate != null
          ? DateTime.parse(widget.planDate!)
          : DateTime(initial.year > 2100 ? initial.year : 2100, 12, 31),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        _startDate = DateUtilsHelper.todayString(picked);
      } else {
        _dueDate = DateUtilsHelper.todayString(picked);
      }
    });
  }

  void _openField(_Field field) {
    FocusScope.of(context).unfocus();
    if (_optionsScroll.hasClients) _optionsScroll.jumpTo(0);
    switch (field) {
      case _Field.start:
      case _Field.due:
        setState(() => _expanded = null);
        _chooseDate(field);
      case _Field.goal:
        setState(() => _expanded = null);
        _chooseGoal();
      default:
        setState(() => _expanded = _expanded == field ? null : field);
    }
  }

  Future<void> _closeSheet() async {
    FocusScope.of(context).unfocus();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (_saving) return;

    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _validationError = '请输入待办名称');
      _titleFocus.requestFocus();
      return;
    }
    if (_invalidDates) {
      FocusScope.of(context).unfocus();
      _optionsScroll.jumpTo(0);
      return;
    }

    setState(() {
      _saving = true;
      _validationError = null;
      _saveError = null;
    });

    final original = widget.task;
    final tags =
        original != null && _tagController.text == original.tags.join(', ')
        ? original.tags
        : _tagController.text
              .split(RegExp('[,，]'))
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();

    try {
      final repo = ref.read(taskRepositoryProvider);
      TodayItem? created;
      if (original != null) {
        final edited = original.copyWith(
          title: _titleController.text == original.title
              ? original.title
              : title,
          description: _descriptionController.text,
          startDate: _startDate,
          clearStartDate: _startDate == null,
          dueDate: _dueDate,
          priority: _priority,
          goalId: _goalId,
          clearGoalId: _goalId == null,
          tags: tags,
          clearDueDate: _dueDate == null,
        );
        if (original.hasSameContent(edited)) {
          await _closeSheet();
          return;
        }
        await repo.updateTask(edited);
      } else {
        final id = await repo.createTask(
          title: title,
          description: _descriptionController.text,
          startDate: _startDate,
          dueDate: _dueDate,
          priority: _priority,
          goalId: _goalId,
          tags: tags,
        );
        if (!mounted) return;
        created = TodayItem(
          id: id,
          title: title,
          isHabit: false,
          completed: false,
          goalName: _goalId == null
              ? null
              : ref.read(_taskGoalProvider(_goalId!)).valueOrNull?.name,
          startDate: _startDate,
          dueDate: _dueDate,
          priority: _priority,
          tags: tags,
        );
      }

      if (!mounted) return;
      refreshAfterTaskChangeDeferred(ref);
      scheduleNotificationsRefresh(ref);
      FocusScope.of(context).unfocus();
      Navigator.pop(context, created);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = error is StateError ? '保存失败，${error.message}' : '保存失败，请重试';
      });
      _optionsScroll.jumpTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entersToday =
        widget.planDate == null &&
        widget.task?.completed != true &&
        _startDate != null &&
        _startDate!.compareTo(DateUtilsHelper.todayString()) > 0;
    final selected = <_Field, Widget>{
      if (_startDate case final date?)
        _Field.start: Text(
          '${DateUtilsHelper.formatDisplay(date, omitCurrentYear: true)} '
          '${entersToday ? '进入今日' : '开始'}',
        ),
      if (_dueDate case final date?)
        _Field.due: Text(
          '${DateUtilsHelper.formatDisplay(date, omitCurrentYear: true)} 截止',
        ),
      if (_goalId != null) _Field.goal: TaskGoalName(goalId: _goalId),
      if (_priority != TaskPriority.medium)
        _Field.priority: Text('${_priority.label}优先级'),
      if (_tagController.text.isNotEmpty)
        _Field.tags: Text(_tagController.text),
      if (_descriptionController.text.isNotEmpty)
        _Field.notes: Text(_descriptionController.text),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '取消',
                  icon: const Icon(CupertinoIcons.xmark, size: 18),
                  color: colors.onSurfaceVariant,
                  onPressed: _saving ? null : _closeSheet,
                ),
                Expanded(
                  child: TextField(
                    controller: _titleController,
                    focusNode: _titleFocus,
                    autofocus: !_isEditing,
                    readOnly: _saving,
                    style: theme.textTheme.titleLarge,
                    decoration: InputDecoration(
                      hintText: '待办名称',
                      hintStyle: theme.textTheme.titleLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      filled: false,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      errorText: _validationError,
                      errorMaxLines: 2,
                    ),
                    textInputAction: TextInputAction.done,
                    onChanged: (value) {
                      if (_validationError != null && value.trim().isNotEmpty) {
                        setState(() => _validationError = null);
                      }
                    },
                    onSubmitted: (_) => _save(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? '保存中' : (_isEditing ? '保存' : '添加')),
                ),
              ],
            ),
            Flexible(
              child: SingleChildScrollView(
                controller: _optionsScroll,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_saveError != null || _invalidDates)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _invalidDates ? '截止日期不能早于开始日期' : _saveError!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ),
                    const Divider(height: 16),
                    Row(
                      children: [
                        for (final field in _Field.values)
                          Expanded(
                            child: _fieldButton(
                              field,
                              field == _expanded || selected.containsKey(field),
                            ),
                          ),
                      ],
                    ),
                    if (_expanded case final field?) _editor(field),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final entry in selected.entries)
                          if (entry.key != _expanded)
                            _chip(entry.key, entry.value),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fieldButton(_Field field, bool selected) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: field.label,
      icon: Icon(field.icon, size: 21),
      isSelected: selected,
      color: selected ? colors.primary : colors.onSurfaceVariant,
      onPressed: _saving ? null : () => _openField(field),
    );
  }

  Widget _chip(_Field field, Widget value) {
    final colors = Theme.of(context).colorScheme;
    return InputChip(
      key: ValueKey(field),
      side: BorderSide.none,
      backgroundColor: colors.primaryContainer,
      avatar: Icon(field.icon, size: 16, color: colors.primary),
      label: DefaultTextStyle.merge(
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: value,
      ),
      labelStyle: TextStyle(color: colors.onPrimaryContainer),
      onPressed: _saving ? null : () => _openField(field),
      deleteIcon: const Icon(CupertinoIcons.xmark_circle_fill, size: 16),
      deleteIconColor: colors.primary,
      deleteButtonTooltipMessage: '清除${field.label}',
      onDeleted: _saving
          ? null
          : () => setState(() {
              switch (field) {
                case _Field.start:
                  _startDate = null;
                case _Field.due:
                  _dueDate = null;
                case _Field.goal:
                  _goalId = null;
                case _Field.priority:
                  _priority = TaskPriority.medium;
                case _Field.tags:
                  _tagController.clear();
                case _Field.notes:
                  _descriptionController.clear();
              }
            }),
    );
  }

  Widget _editor(_Field field) {
    if (field == _Field.priority) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: CupertinoSlidingSegmentedControl<TaskPriority>(
          groupValue: _priority,
          children: {
            for (final priority in TaskPriority.values)
              priority: Text('${priority.label}优先级'),
          },
          onValueChanged: (priority) {
            if (priority == null || _saving) return;
            setState(() {
              _priority = priority;
              _expanded = null;
            });
          },
        ),
      );
    }
    final tags = field == _Field.tags;
    return TextField(
      key: ValueKey(field),
      controller: tags ? _tagController : _descriptionController,
      autofocus: true,
      readOnly: _saving,
      maxLines: tags ? 1 : 4,
      minLines: 1,
      textInputAction: tags ? TextInputAction.done : TextInputAction.newline,
      onSubmitted: (_) => setState(() => _expanded = null),
      decoration: InputDecoration(
        labelText: field.label,
        hintText: tags ? '个人，工作' : null,
        suffixIcon: IconButton(
          tooltip: '收起${field.label}',
          icon: const Icon(CupertinoIcons.checkmark, size: 18),
          onPressed: _saving ? null : () => _openField(field),
        ),
      ),
    );
  }
}
