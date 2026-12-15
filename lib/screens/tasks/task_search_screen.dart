import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui_feedback.dart';
import '../../providers/providers.dart';
import '../../repositories/task_search_repository.dart';
import '../../utils/date_utils.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';
import 'task_search_filters.dart';
import 'tasks_screen.dart';

final taskSearchRepositoryProvider = Provider(
  (ref) => TaskSearchRepository(ref.watch(databaseProvider)),
);

class TaskSearchScreen extends ConsumerStatefulWidget {
  const TaskSearchScreen({super.key});

  @override
  ConsumerState<TaskSearchScreen> createState() => _TaskSearchScreenState();
}

class _TaskSearchScreenState extends ConsumerState<TaskSearchScreen> {
  static const _pageSize = 40;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _results = <SearchHit>[];
  final _saving = <String>{};
  var _scope = SearchScope.all;
  var _filters = const SearchFilters();
  Timer? _debounce;
  int _generation = 0;
  bool _busy = true;
  bool _refreshing = false;
  bool _more = false;
  bool _failed = false;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _restart({bool typing = false}) {
    _debounce?.cancel();
    _generation++;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _results.clear();
      _busy = true;
      _more = _failed = _refreshing = false;
    });
    if (typing) {
      _debounce = Timer(const Duration(milliseconds: 250), _load);
    } else {
      _load();
    }
  }

  Future<void> _load({bool refresh = false}) async {
    if (refresh) {
      // 使正在加载的旧分页失效，等新的完整结果返回后再替换列表。
      _debounce?.cancel();
      _generation++;
    }
    final generation = _generation;
    final count = refresh && _results.length > _pageSize
        ? _results.length
        : _pageSize;
    if (!_busy || refresh) {
      setState(() {
        _busy = true;
        _refreshing = refresh;
      });
    }
    try {
      final rows = await ref
          .read(taskSearchRepositoryProvider)
          .search(
            today: DateUtilsHelper.todayString(),
            keyword: _text.text,
            scope: _scope,
            filters: _filters,
            offset: refresh ? 0 : _results.length,
            limit: count + 1,
          );
      if (!mounted || generation != _generation) return;
      setState(() {
        if (refresh) _results.clear();
        _results.addAll(rows.take(count));
        _more = rows.length > count;
        _failed = _busy = _refreshing = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        if (!refresh || _results.isEmpty) _failed = true;
        _busy = _refreshing = false;
      });
      if (refresh) rethrow;
    }
  }

  Future<void> _filter() async {
    if (_opening) return;
    _opening = true;
    FocusScope.of(context).unfocus();
    try {
      final options = await ref.read(taskSearchRepositoryProvider).options();
      if (!mounted) return;
      final filters = await showModalBottomSheet<SearchFilters>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => TaskSearchFilters(options: options, initial: _filters),
      );
      if (!mounted || filters == null) return;
      _filters = filters;
      if (filters.period?.field == SearchDate.completed) {
        _scope = SearchScope.done;
      } else if (filters.tasksOnly && !_scopes.contains(_scope)) {
        _scope = SearchScope.tasks;
      }
      _restart();
    } catch (error) {
      if (mounted) showOperationError(context, action: '读取筛选项', error: error);
    } finally {
      _opening = false;
    }
  }

  Future<void> _open(SearchHit hit) async {
    if (_opening) return;
    _opening = true;
    FocusScope.of(context).unfocus();
    try {
      if (hit.scope == SearchScope.tasks) {
        await editTaskById(context, ref, hit.id);
      } else {
        await context.push('/goals/${Uri.encodeComponent(hit.goalId!)}');
      }
      if (mounted) _restart();
    } finally {
      _opening = false;
    }
  }

  Future<void> _complete(SearchHit hit) async {
    if (!_saving.add(hit.id)) return;
    setState(() {});
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await ref
          .read(taskRepositoryProvider)
          .setCompleted(hit.id, !hit.completed);
      refreshTaskContainer(container);
      Future.microtask(
        container.read(notificationServiceProvider).rescheduleAll,
      );
      if (mounted) _restart();
    } catch (error) {
      if (mounted) showOperationError(context, action: '更新待办', error: error);
    } finally {
      if (mounted) setState(() => _saving.remove(hit.id));
    }
  }

  List<SearchScope> get _scopes {
    if (_filters.period?.field == SearchDate.completed) {
      return [SearchScope.done];
    }
    if (!_filters.tasksOnly) return SearchScope.values;
    return [
      SearchScope.tasks,
      SearchScope.open,
      SearchScope.done,
      SearchScope.future,
    ];
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(dayRevisionProvider, (_, _) => _restart());
    final summary = [
      if (_filters.goal case final goal?) goal.name,
      if (_filters.priority case final priority?) '${priority.label}优先级',
      if (_filters.tag case final tag?) '#$tag',
      if (_filters.period case final period?)
        '${period.field.label} ${periodLabel(period)}',
    ];
    return Scaffold(
      appBar: MemoAppBar(
        title: TextField(
          controller: _text,
          autofocus: true,
          style: Theme.of(context).textTheme.bodyLarge,
          textInputAction: TextInputAction.search,
          onChanged: (_) => _restart(typing: true),
          onSubmitted: (_) => _restart(),
          decoration: InputDecoration(
            hintText: '搜索名称、说明或标签',
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            suffixIcon: _text.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空关键词',
                    icon: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 18,
                    ),
                    onPressed: () {
                      _text.clear();
                      _restart();
                    },
                  ),
          ),
        ),
        actions: [
          MemoAppBar.action(
            icon: CupertinoIcons.slider_horizontal_3,
            tooltip: '筛选',
            onPressed: _filter,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                spacing: 8,
                children: [
                  for (final scope in _scopes)
                    ChoiceChip(
                      label: Text(scope.label),
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      backgroundColor: Theme.of(context).colorScheme.surface,
                      showCheckmark: false,
                      selected: _scope == scope,
                      onSelected: (_) {
                        _scope = scope;
                        _restart();
                      },
                    ),
                ],
              ),
            ),
            if (summary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: _filter,
                        child: Text(
                          summary.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        _filters = const SearchFilters();
                        _scope = SearchScope.all;
                        _restart();
                      },
                      child: const Text('清空筛选'),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: MemoRefreshIndicator(
                action: '刷新搜索结果',
                onRefresh: () => _load(refresh: true),
                child: ListView.builder(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: _results.length + 1,
                  itemBuilder: (context, index) => index < _results.length
                      ? _tile(_results[index])
                      : _footer(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer() {
    if (_busy && !_refreshing) return const LinearProgressIndicator();
    if (_failed || _more) {
      return TextButton(
        onPressed: _busy ? null : _load,
        child: Text(_failed ? '搜索失败，重试' : '加载更多'),
      );
    }
    if (_results.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 32),
        child: Center(child: Text('没有符合条件的结果')),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _tile(SearchHit hit) {
    final task = hit.scope == SearchScope.tasks;
    final details = [
      hit.scope.label,
      ?hit.goalName,
      if (hit.priority case final priority?) '${priority.label}优先级',
      if (hit.completedDate case final day?) '$day 完成',
      if (hit.start case final day?) '$day 开始',
      if (hit.due case final day?) '$day 截止',
      ?hit.tags,
      if (_filters.period?.field == SearchDate.created)
        '${DateUtilsHelper.formatDateTime(hit.createdAt)} 创建',
    ];
    return Card(
      key: ValueKey('${hit.scope.name}:${hit.id}'),
      child: ListTile(
        onTap: () => _open(hit),
        leading: task
            ? Checkbox(
                value: hit.completed,
                semanticLabel: '${hit.completed ? '恢复' : '完成'}待办「${hit.title}」',
                onChanged: _saving.contains(hit.id)
                    ? null
                    : (_) => _complete(hit),
              )
            : Icon(
                hit.scope == SearchScope.goals
                    ? CupertinoIcons.scope
                    : CupertinoIcons.repeat,
              ),
        title: Text(
          hit.title,
          style: hit.completed
              ? const TextStyle(decoration: TextDecoration.lineThrough)
              : null,
        ),
        subtitle: Text(details.join(' · ')),
        trailing: Icon(
          task ? CupertinoIcons.pencil : CupertinoIcons.chevron_right,
          size: 18,
        ),
      ),
    );
  }
}
