import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/enums.dart';
import '../../providers/providers.dart';
import '../../widgets/memo_app_bar.dart';
import 'goal_components.dart';

class GoalFormScreen extends ConsumerStatefulWidget {
  const GoalFormScreen({super.key, this.goalId});

  final String? goalId;

  @override
  ConsumerState<GoalFormScreen> createState() => _GoalFormScreenState();
}

class _GoalFormScreenState extends ConsumerState<GoalFormScreen> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  GoalDifficulty _difficulty = GoalDifficulty.medium;
  GoalStatus _status = GoalStatus.inProgress;
  String? _startDate;
  String? _targetDate;
  bool _loading = true;
  bool _saving = false;
  bool _notFound = false;

  bool get _isEditing => widget.goalId != null;

  @override
  void initState() {
    super.initState();
    if (_isEditing) {
      _loadGoal();
    } else {
      _loading = false;
    }
  }

  Future<void> _loadGoal() async {
    final goal = await ref
        .read(goalRepositoryProvider)
        .getGoalById(widget.goalId!);
    if (!mounted) return;
    if (goal != null) {
      _nameController.text = goal.name;
      _descController.text = goal.description;
      setState(() {
        _difficulty = goal.difficulty;
        _status = goal.status;
        _startDate = goal.startDate;
        _targetDate = goal.targetDate;
        _loading = false;
      });
    } else {
      setState(() {
        _notFound = true;
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入目标名称')));
      return;
    }
    if (_startDate != null &&
        _targetDate != null &&
        _startDate!.compareTo(_targetDate!) > 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('预计完成日期不能早于开始日期')));
      return;
    }

    setState(() => _saving = true);
    final repo = ref.read(goalRepositoryProvider);
    try {
      if (_isEditing) {
        final existing = await repo.getGoalById(widget.goalId!);
        if (existing == null) {
          throw StateError('目标不存在或已被删除');
        }
        await repo.updateGoal(
          existing.copyWith(
            name: name,
            description: _descController.text.trim(),
            difficulty: _difficulty,
            status: _status,
            startDate: _startDate,
            targetDate: _targetDate,
            clearStartDate: _startDate == null,
            clearTargetDate: _targetDate == null,
          ),
        );
      } else {
        await repo.createGoal(
          name: name,
          description: _descController.text.trim(),
          difficulty: _difficulty,
          startDate: _startDate,
          targetDate: _targetDate,
        );
      }
      if (!mounted) return;
      refreshAfterMutation(ref, goalId: widget.goalId);
      context.pop();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败: $error')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_notFound) {
      return Scaffold(
        appBar: const MemoAppBar(title: Text('编辑目标')),
        body: const Center(child: Text('目标不存在或已被删除')),
      );
    }

    return Scaffold(
      appBar: MemoAppBar(
        title: Text(_isEditing ? '编辑目标' : '新建目标'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(hintText: '目标名称'),
                      style: Theme.of(context).textTheme.titleMedium,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _descController,
                      decoration: const InputDecoration(hintText: '描述（选填）'),
                      minLines: 2,
                      maxLines: 3,
                    ),
                    const SizedBox(height: 16),
                    Text('难度', style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 6),
                    GoalSegments<GoalDifficulty>(
                      value: _difficulty,
                      labels: {
                        for (final d in GoalDifficulty.values) d: d.label,
                      },
                      onChanged: (value) => setState(() => _difficulty = value),
                    ),
                    if (_isEditing) ...[
                      const SizedBox(height: 16),
                      Text('状态', style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 6),
                      GoalSegments<GoalStatus>(
                        value: _status,
                        labels: {for (final s in GoalStatus.values) s: s.label},
                        onChanged: (value) => setState(() => _status = value),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  GoalDateTile(
                    label: '开始日期',
                    value: _startDate,
                    onChanged: (date) => setState(() => _startDate = date),
                  ),
                  const Divider(indent: 16),
                  GoalDateTile(
                    label: '预计完成日期',
                    value: _targetDate,
                    onChanged: (date) => setState(() => _targetDate = date),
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
