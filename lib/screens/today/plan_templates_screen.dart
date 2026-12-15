import 'package:flutter/material.dart';

import '../../core/ui_feedback.dart';
import '../../models/day_plan.dart';
import '../../repositories/plan_repository.dart';
import '../../widgets/memo_app_bar.dart';
import 'plan_block_editor.dart';

const _week = ['一', '二', '三', '四', '五', '六', '日'];

class PlanTemplatesScreen extends StatefulWidget {
  const PlanTemplatesScreen({
    super.key,
    required this.repo,
    required this.blocks,
    required this.dayLabel,
    required this.canApply,
  });
  final PlanRepository repo;
  final List<PlanBlock> blocks;
  final String dayLabel;
  final bool Function() canApply;

  @override
  State<PlanTemplatesScreen> createState() => _PlanTemplatesScreenState();
}

class _PlanTemplatesScreenState extends State<PlanTemplatesScreen> {
  late Future<List<PlanTemplate>> _templates = widget.repo.templates();

  void _reload() {
    final refreshed = widget.repo.templates();
    setState(() {
      _templates = refreshed;
    });
  }

  Future<void> _edit(
    List<PlanTemplate> all, {
    PlanTemplate? existing,
    bool copy = false,
  }) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _TemplateEditor(
          repo: widget.repo,
          all: all,
          existing: existing,
          initial:
              existing?.blocks ??
              (copy
                  ? [for (final b in widget.blocks) b.withKeys(const [])]
                  : const []),
        ),
      ),
    );
    if (mounted && saved == true) _reload();
  }

  Future<void> _apply([PlanTemplate? template]) async {
    if (widget.blocks.isNotEmpty &&
        !await confirmPlanChange(
          context,
          template == null
              ? '清空${widget.dayLabel}的规划？'
              : '套用「${template.name}」？',
          '${widget.dayLabel}的时间段和事项分配将被${template == null ? '清空' : '替换'}，待办、完成记录和每周设置会保留。',
          template == null ? '清空' : '替换',
        )) {
      return;
    }
    if (!mounted) return;
    if (!widget.canApply()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已跨天，原日期的规划未更改。请返回规划页重新选择日期。')),
      );
      return;
    }
    Navigator.pop(context, template?.blocks ?? <PlanBlock>[]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: MemoAppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('时间模板 · ${widget.dayLabel}'),
        ),
      ),
      body: FutureBuilder<List<PlanTemplate>>(
        future: _templates,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: _reload,
                child: const Text('加载失败，点此重试'),
              ),
            );
          }
          final all = snapshot.data;
          if (all == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              10,
              16,
              MediaQuery.paddingOf(context).bottom + 20,
            ),
            children: [
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.add_rounded),
                      title: const Text('新建模板'),
                      onTap: () => _edit(all),
                    ),
                    if (widget.blocks.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.bookmark_add_outlined),
                        title: Text('将${widget.dayLabel}存为模板'),
                        subtitle: const Text('只保存时间段和名称'),
                        onTap: () => _edit(all, copy: true),
                      ),
                  ],
                ),
              ),
              if (all.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 16, 10, 8),
                  child: Text(
                    '编辑模板可设置按星期自动套用',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                for (final t in all)
                  Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.only(left: 14, right: 6),
                      title: Text(
                        t.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${t.blocks.length} 段 · ${t.days.isEmpty ? '手动套用' : '周${t.days.map((i) => _week[i - 1]).join('、')}'}',
                      ),
                      onTap: () => _edit(all, existing: t),
                      trailing: TextButton(
                        onPressed: () => _apply(t),
                        child: const Text('套用'),
                      ),
                    ),
                  ),
              ],
              if (widget.blocks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: TextButton(
                    onPressed: () => _apply(),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    child: Text('清空${widget.dayLabel}的规划'),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor({
    required this.repo,
    required this.initial,
    required this.existing,
    required this.all,
  });
  final PlanRepository repo;
  final List<PlanBlock> initial;
  final PlanTemplate? existing;
  final List<PlanTemplate> all;
  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late List<PlanBlock> _blocks = widget.initial;
  late final _days = {...?widget.existing?.days};
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _edit([PlanBlock? block]) async {
    final initial =
        block ??
        PlanBlock.nextFree(_blocks, _blocks.isEmpty ? 480 : _blocks.last.end);
    if (initial == null) {
      setState(() => _error = '没有可用的 15 分钟空档');
      return;
    }
    final result = await editPlanBlock(
      context,
      blocks: _blocks,
      initial: initial,
    );
    if (mounted && result != null) {
      setState(() {
        _blocks = result;
        _error = null;
      });
    }
  }

  Future<void> _submit({bool delete = false}) async {
    final name = _name.text.trim();
    final old = widget.existing?.name;
    if (delete) {
      if (!await confirmPlanChange(
        context,
        '删除「$old」？',
        '同时取消此模板的每周设置，已生成的规划保留。',
        '删除',
      )) {
        return;
      }
    } else {
      if (name.isEmpty ||
          _blocks.isEmpty ||
          widget.all.any((t) => t.name == name && name != old)) {
        setState(
          () => _error = name.isEmpty
              ? '请填写模板名称'
              : _blocks.isEmpty
              ? '请添加时间段'
              : '模板名称已存在',
        );
        return;
      }
      final changes = [
        for (final t in widget.all)
          if (t.name != old)
            for (final day in t.days.intersection(_days))
              '周${_week[day - 1]} · ${t.name}',
      ];
      if (changes.isNotEmpty &&
          !await confirmPlanChange(
            context,
            '更改每周设置？',
            '${changes.join('\n')}\n以上日期以后将改用「$name」，已安排的日期保留。',
            '更改',
          )) {
        return;
      }
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      if (delete) {
        await widget.repo.deleteTemplate(old!);
      } else {
        await widget.repo.saveTemplate(
          PlanTemplate(name, _blocks, _days),
          previousName: old,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showOperationError(
        context,
        action: delete ? '删除模板' : '保存模板',
        error: error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: MemoAppBar(
        title: Text(widget.existing == null ? '新建模板' : '编辑模板'),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => _submit(),
            child: const Text('保存'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_error != null)
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                18,
                12,
                18,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              children: [
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(hintText: '模板名称'),
                ),
                const SizedBox(height: 20),
                Text('按星期自动套用', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 3,
                  children: [
                    for (var i = 1; i <= 7; i++)
                      FilterChip(
                        label: Text(_week[i - 1]),
                        tooltip: '周${_week[i - 1]}',
                        showCheckmark: false,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                        selected: _days.contains(i),
                        onSelected: (selected) => setState(() {
                          if (selected) {
                            _days.add(i);
                          } else {
                            _days.remove(i);
                          }
                        }),
                      ),
                  ],
                ),
                Text(
                  '不选则手动套用。当天已有安排或手动清空后，保持当天的选择。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 20),
                for (final block in _blocks)
                  Card(
                    child: ListTile(
                      title: Text(block.name.isEmpty ? '自由安排' : block.name),
                      subtitle: Text(block.range),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _edit(block),
                    ),
                  ),
                TextButton.icon(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('添加时间段'),
                ),
                if (widget.existing != null)
                  TextButton(
                    onPressed: _busy ? null : () => _submit(delete: true),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    child: const Text('删除模板'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
