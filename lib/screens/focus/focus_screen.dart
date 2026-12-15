import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../../services/focus_session.dart';
import '../../services/notification_service.dart';
import '../../utils/date_utils.dart';
import '../../widgets/memo_app_bar.dart';
import 'focus_dial.dart';
import 'focus_history_screen.dart';

class FocusScreen extends ConsumerStatefulWidget {
  const FocusScreen({super.key});

  @override
  ConsumerState<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends ConsumerState<FocusScreen>
    with WidgetsBindingObserver {
  FocusSession? _session;
  Timer? _timer;
  String? _notice;
  bool _busy = false;
  bool _foreground = true;
  bool _loadFailed = false;
  bool _canOpenNotificationSettings = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(restoredDataProvider, (_, _) => _load(restored: true));
    _load();
  }

  Future<void> _load({bool restored = false}) async {
    final generation = ++_generation;
    _timer?.cancel();
    if (restored) setState(() => _session = null);
    try {
      final current = await ref.read(focusStoreProvider).load(DateTime.now());
      if (!mounted || generation != _generation) return;
      setState(() {
        _session = current;
        _loadFailed = false;
        _notice = null;
        _canOpenNotificationSettings = false;
      });
      _scheduleTick();
      if (restored) {
        final service = ref.read(notificationServiceProvider);
        // 等待系统响应期间，用户可能已暂停计时，或再次恢复了另一份备份。
        bool stillCurrent() =>
            mounted &&
            generation == _generation &&
            identical(current, _session);
        try {
          await service.cancelFocusEnd();
          if (stillCurrent() && current.deadline != null) {
            final requested = await service.hasRequestedPermission();
            if (!stillCurrent()) return;
            if (!requested) {
              throw const FormatException();
            }
            await service.scheduleFocusEnd(
              current.deadline!,
              isBreak: current.isBreak,
            );
          }
        } catch (_) {
          if (stillCurrent()) {
            setState(() => _notice = '专注已恢复。请检查通知权限，暂停并继续可重排提醒。');
          }
        }
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _loadFailed = true);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_foreground) _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _scheduleTick() {
    _timer?.cancel();
    final session = _session;
    if (!_foreground || session == null || _loadFailed) return;
    final now = DateTime.now();
    if (session.deadline != null) {
      final left = session.remaining(now);
      final delay = left > const Duration(seconds: 1)
          ? const Duration(seconds: 1)
          : left;
      // 状态写入或系统权限对话框结束后，立即复核截止时间。
      if (delay == Duration.zero && _busy) return;
      _timer = Timer(delay, _tick);
    } else if (session.completedOn(now) > 0) {
      final tomorrow = DateTime(now.year, now.month, now.day + 1);
      _timer = Timer(tomorrow.difference(now), _tick);
    }
  }

  void _tick() {
    final session = _session;
    if (session == null || _loadFailed) return;
    final now = DateTime.now();
    if (!_busy && !identical(session, session.settle(now).refreshDay(now))) {
      unawaited(_change((current) => current));
      return;
    }
    setState(() {});
    _scheduleTick();
  }

  Future<void> _change(
    FutureOr<FocusSession> Function(FocusSession) apply, {
    bool updateAlarm = false,
  }) async {
    final original = _session;
    if (_busy || original == null) return;
    final generation = _generation;
    final store = ref.read(focusStoreProvider);
    setState(() {
      _busy = true;
      _notice = null;
      _canOpenNotificationSettings = false;
    });
    try {
      final now = DateTime.now();
      final settled = original.settle(now);
      final elapsed = !identical(settled, original);
      final current = settled.refreshDay(now);
      final proposed = elapsed ? current : await apply(current);
      final savedAt = DateTime.now();
      final next = proposed.refreshDay(savedAt);
      if (identical(original, next)) return;
      if (!mounted || generation != _generation) return;
      final saved = await store.save(original, next, savedAt);
      if (!mounted || generation != _generation) return;
      setState(() => _session = saved);
      ref.invalidate(focusDaysProvider);
      _scheduleTick();
      if (saved.encode() != next.encode()) return;
      if (updateAlarm && !elapsed && !(original.isReady && next.isReady)) {
        final notifications = ref.read(notificationServiceProvider);
        try {
          if (next.deadline != null) {
            await notifications.scheduleFocusEnd(
              next.deadline!,
              isBreak: next.isBreak,
            );
          } else {
            await notifications.cancelFocusEnd();
          }
        } catch (error) {
          if (!mounted || generation != _generation) return;
          setState(() {
            _canOpenNotificationSettings =
                error is FocusNotificationPermissionException;
            if (next.deadline == null) {
              _notice = '原到时提醒未能撤销，仍可能收到一次通知。';
            } else if (error is FormatException) {
              final recovery = _canOpenNotificationSettings
                  ? '。调整后，暂停并继续可重试本轮提醒。'
                  : '';
              _notice = '计时已开始。${error.message}$recovery';
            } else {
              _notice = '计时已开始，到时通知未能安排。暂停并继续可重试本轮提醒。';
            }
          });
        }
      }
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        if (!identical(original, original.settle(DateTime.now()))) {
          _loadFailed = true;
        } else {
          _notice = '专注进度未能更新，请重试。';
        }
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scheduleTick();
      }
    }
  }

  Future<void> _startOrPause() => _change((session) async {
    if (session.deadline != null) return session.pause(DateTime.now());
    final selected = session.subject;
    if (session.isReady && !session.isBreak && selected != null) {
      final today = DateUtilsHelper.todayString();
      final summary = await ref.read(todaySummaryProvider(today).future);
      final target = FocusSubject.choices(summary.items)
          .where(
            (item) =>
                item.id == selected.id && item.isHabit == selected.isHabit,
          )
          .firstOrNull;
      if (target == null) {
        _notice = '事项已移出今日，已取消关联。';
        return session.select(null);
      }
      session = session.select(target);
    }
    return session.start(DateTime.now());
  }, updateAlarm: true);

  Future<void> _end() async {
    final session = _session!;
    if (!session.isBreak) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('提前结束专注？'),
          content: const Text('本轮将记为中断。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留计时'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('结束本轮'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true || !identical(session, _session)) {
        return;
      }
    }
    await _change(
      (current) => current.endEarly(),
      updateAlarm: !session.isReady,
    );
  }

  Future<void> _select() async {
    final choice = await showModalBottomSheet<({FocusSubject? item})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => const _SubjectPicker(),
    );
    if (choice != null && mounted) {
      await _change((current) => current.select(choice.item));
    }
  }

  Future<void> _configure() async {
    final form = GlobalKey<FormState>();
    final plan = _session!.plan;
    var minutes = plan.minutes;
    var shortBreak = plan.shortBreak;
    var longBreak = plan.longBreak;
    var rounds = plan.rounds;
    final edited = await showModalBottomSheet<FocusPlan>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        void save() {
          if (form.currentState!.validate()) {
            form.currentState!.save();
            Navigator.pop(context, (
              minutes: minutes,
              rounds: rounds,
              shortBreak: shortBreak,
              longBreak: longBreak,
            ));
          }
        }

        TextFormField field({
          required String label,
          required String unit,
          required int initial,
          required int max,
          required ValueChanged<int> onSaved,
          bool last = false,
        }) => TextFormField(
          initialValue: initial.toString(),
          textAlign: TextAlign.end,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: Theme.of(context).colorScheme.primary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            prefixIcon: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            ),
            suffixText: ' $unit',
            suffixStyle: Theme.of(context).textTheme.bodySmall,
          ),
          keyboardType: TextInputType.number,
          textInputAction: last ? TextInputAction.done : TextInputAction.next,
          selectAllOnFocus: true,
          validator: (text) {
            final value = int.tryParse(text?.trim() ?? '');
            return value != null && value >= 1 && value <= max
                ? null
                : '请输入 1 至 $max 的整数';
          },
          onSaved: (text) => onSaved(int.parse(text!.trim())),
          onFieldSubmitted: last ? (_) => save() : null,
        );

        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('取消'),
                      ),
                      Expanded(
                        child: Text(
                          '专注设置',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      TextButton(onPressed: save, child: const Text('保存')),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    child: Form(
                      key: form,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          field(
                            label: '每轮专注',
                            unit: '分钟',
                            initial: minutes,
                            max: FocusSession.maxMinutes,
                            onSaved: (value) => minutes = value,
                          ),
                          const SizedBox(height: 8),
                          field(
                            label: '短休息',
                            unit: '分钟',
                            initial: shortBreak,
                            max: FocusSession.maxMinutes,
                            onSaved: (value) => shortBreak = value,
                          ),
                          const SizedBox(height: 8),
                          field(
                            label: '长休息',
                            unit: '分钟',
                            initial: longBreak,
                            max: FocusSession.maxMinutes,
                            onSaved: (value) => longBreak = value,
                          ),
                          const SizedBox(height: 8),
                          field(
                            label: '每组轮数',
                            unit: '轮',
                            initial: rounds,
                            max: FocusSession.maxRounds,
                            onSaved: (value) => rounds = value,
                            last: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (edited != null && mounted) {
      await _change((session) => session.configure(edited));
    }
  }

  Future<void> _openNotificationSettings() async {
    try {
      await ref.read(notificationServiceProvider).openNotificationSettings();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请在系统设置中打开 Memo 的通知设置')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Scaffold(
      appBar: MemoAppBar(
        title: const Text('番茄时钟'),
        actions: [
          MemoAppBar.action(
            icon: CupertinoIcons.time,
            tooltip: '专注记录',
            onPressed: session == null || _busy
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FocusHistoryScreen(),
                    ),
                  ),
          ),
          if (session?.canConfigure == true && !_loadFailed)
            MemoAppBar.action(
              icon: CupertinoIcons.slider_horizontal_3,
              tooltip: '专注设置',
              onPressed: _busy ? null : _configure,
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: _loadFailed
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('专注进度读取失败'),
                    TextButton(onPressed: _load, child: const Text('重新读取')),
                  ],
                )
              : session == null
              ? const CircularProgressIndicator()
              : SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: _controls(context, session),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _controls(BuildContext context, FocusSession session) {
    final now = DateTime.now();
    final remaining = session.remaining(now);
    final running = session.deadline != null;
    final paused = session.pausedTime != null;
    final scheme = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;
    final accent = session.isBreak ? scheme.tertiary : scheme.primary;
    final item = session.subject;
    final canComplete =
        session.isBreak &&
        session.isReady &&
        item != null &&
        (ref
                .watch(todaySummaryProvider(DateUtilsHelper.todayString(now)))
                .valueOrNull
                ?.items
                .any((e) => e.id == item.id && e.isHabit == item.isHabit) ??
            false);
    final canSelect = session.canConfigure;
    final action = running
        ? '暂停'
        : paused
        ? '继续'
        : '开始';
    final phase = session.isBreak ? '休息' : '专注';
    final showEnd = !session.isReady || session.isBreak;
    final short = MediaQuery.sizeOf(context).height < 700;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FocusDial(session: session, remaining: remaining, accent: accent),
        SizedBox(height: short ? 12 : 22),
        if (item != null || canSelect)
          TextButton.icon(
            style: TextButton.styleFrom(
              backgroundColor: scheme.surface,
              foregroundColor: scheme.onSurfaceVariant,
              disabledForegroundColor: scheme.onSurfaceVariant,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            ),
            icon: Icon(
              item == null
                  ? CupertinoIcons.link
                  : item.isHabit
                  ? CupertinoIcons.repeat
                  : CupertinoIcons.checkmark_circle,
              size: 18,
            ),
            label: Text(
              item?.title ?? '关联事项',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              semanticsLabel: item == null
                  ? '关联今日事项'
                  : '${item.title}，${item.detail}',
            ),
            onPressed: canSelect && !_busy ? _select : null,
          ),
        SizedBox(height: short ? 14 : 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filled(
              onPressed: _busy ? null : _startOrPause,
              tooltip: '$action$phase',
              style: IconButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: session.isBreak
                    ? (scheme.brightness == Brightness.dark
                          ? Colors.black
                          : Colors.white)
                    : scheme.onPrimary,
                fixedSize: const Size.square(72),
                shape: const CircleBorder(),
              ),
              iconSize: 31,
              icon: Icon(
                running ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
              ),
            ),
            if (showEnd) ...[
              const SizedBox(width: 18),
              IconButton.filledTonal(
                tooltip: session.isBreak
                    ? (session.isReady ? '跳过休息' : '结束休息')
                    : '提前结束专注',
                onPressed: _busy ? null : _end,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(56),
                  shape: const CircleBorder(),
                  backgroundColor: scheme.surface,
                  foregroundColor: scheme.onSurfaceVariant,
                ),
                icon: Icon(
                  session.isBreak && session.isReady
                      ? CupertinoIcons.forward_end_fill
                      : CupertinoIcons.stop_fill,
                ),
              ),
            ],
          ],
        ),
        SizedBox(height: short ? 12 : 20),
        Text(
          '今日 ${session.completedOn(now)} 轮',
          style: type.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        if (canComplete)
          TextButton.icon(
            onPressed: _busy ? null : () => _completeSubject(item),
            icon: const Icon(CupertinoIcons.checkmark_circle, size: 19),
            label: Text(item.isHabit ? '打卡关联习惯' : '完成关联待办'),
          ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(_notice!, style: type.bodyMedium),
            ),
          ),
        if (_canOpenNotificationSettings)
          TextButton(
            onPressed: _openNotificationSettings,
            child: const Text('打开系统通知设置'),
          ),
      ],
    );
  }

  Future<void> _completeSubject(FocusSubject item) async {
    final generation = _generation;
    setState(() => _busy = true);
    try {
      final day = DateUtilsHelper.todayString();
      final today = await ref.refresh(todaySummaryProvider(day).future);
      if (!mounted || generation != _generation) return;
      final target = today.items
          .where((e) => e.id == item.id && e.isHabit == item.isHabit)
          .firstOrNull;
      if (target == null || day != DateUtilsHelper.todayString()) {
        setState(() => _notice = '该事项已完成或已移出今日。');
        return;
      }
      final service = ref.read(todayServiceProvider);
      if (item.isHabit) {
        await ref
            .read(habitRepositoryProvider)
            .setCompletion(item.id, day, true);
      } else {
        await ref.read(taskRepositoryProvider).setCompleted(item.id, true);
      }
      if (!mounted || generation != _generation) return;
      refreshAfterTaskChangeDeferred(ref, habitChanged: item.isHabit);
      scheduleNotificationsRefresh(ref);
      setState(() => _notice = '已完成「${target.title}」');
      try {
        await service.clearItemOrder(target);
      } catch (_) {
        if (mounted && generation == _generation) {
          setState(() => _notice = '已完成「${target.title}」，排序未能更新。');
        }
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _notice = '更新失败，请到今日页面核对。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _SubjectPicker extends ConsumerWidget {
  const _SubjectPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = DateUtilsHelper.todayString();
    final provider = todaySummaryProvider(today);
    return FractionallySizedBox(
      heightFactor: .65,
      child: Column(
        children: [
          Text('关联事项', style: Theme.of(context).textTheme.titleMedium),
          ListTile(
            leading: const Icon(CupertinoIcons.clear_circled),
            title: const Text('不关联'),
            onTap: () => Navigator.pop(context, (item: null as FocusSubject?)),
          ),
          Expanded(
            child: ref
                .watch(provider)
                .whenStable(
                  onRetry: () => ref.invalidate(provider),
                  data: (summary) {
                    if (summary.items.isEmpty) {
                      return const Center(child: Text('暂无待办'));
                    }
                    final choices = FocusSubject.choices(summary.items);
                    return ListView.builder(
                      itemCount: choices.length,
                      itemBuilder: (context, index) {
                        final item = choices[index];
                        return ListTile(
                          key: ValueKey('focus-${item.isHabit}-${item.id}'),
                          leading: Icon(
                            item.isHabit
                                ? CupertinoIcons.repeat
                                : CupertinoIcons.checkmark_circle,
                          ),
                          title: Text(item.title),
                          subtitle: Text(item.detail),
                          onTap: () => Navigator.pop(context, (item: item)),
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
