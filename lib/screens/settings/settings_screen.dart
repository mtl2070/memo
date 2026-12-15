import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/constants.dart';
import '../../providers/providers.dart';
import '../../services/backup_service.dart';
import '../../services/notification_service.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_picker.dart';
import 'backup_dialog.dart';

final _installedVersionProvider = FutureProvider<String>(
  (ref) async => (await PackageInfo.fromPlatform()).version,
);

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  bool? _notificationsEnabled;
  ReminderTime? _reminderTime;
  ReminderSchedule? _schedule;
  bool _canUseExact = true;
  String? _deliveryProblem;
  bool _changingReminder = false;
  bool _backupBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadNotificationPrefs();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !_changingReminder &&
        !_backupBusy) {
      _loadNotificationPrefs();
    }
  }

  Future<void> _loadNotificationPrefs() async {
    final service = ref.read(notificationServiceProvider);
    final enabled = await service.isEnabled();
    final reminderTime = await service.getReminderTime();
    final schedule = await service.getReminderSchedule();
    var canUseExact = true;
    String? deliveryProblem;
    if (enabled || await service.hasRequestedPermission()) {
      try {
        canUseExact = await service.canUseExactReminders();
        deliveryProblem = await service.deliveryProblem();
      } catch (_) {
        deliveryProblem = '当前无法读取通知权限，可在系统设置中检查';
      }
    }
    if (mounted) {
      setState(() {
        _notificationsEnabled = enabled;
        _reminderTime = reminderTime;
        _schedule = schedule;
        _canUseExact = canUseExact;
        _deliveryProblem = deliveryProblem;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final version = ref.watch(_installedVersionProvider).valueOrNull;
    final schedule = _schedule;
    final interval =
        schedule != null && schedule.frequency != ReminderFrequency.daily;
    final busy = _changingReminder || _backupBusy;
    final editable = schedule != null && !busy;
    final enabled = _notificationsEnabled ?? false;
    final canToggle = _notificationsEnabled != null && !busy;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: const MemoAppBar(title: Text('设置')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          MediaQuery.paddingOf(context).bottom + 16,
        ),
        children: [
          _SettingsGroup(
            title: '提醒',
            footer:
                !interval && enabled && theme.platform == TargetPlatform.windows
                ? '打开应用时续排未来 ${NotificationService.windowsDailyDays} 天的提醒。'
                : null,
            children: [
              MergeSemantics(
                child: ListTile(
                  leading: const Icon(CupertinoIcons.bell),
                  title: const Text('待办提醒'),
                  enabled: canToggle,
                  onTap: canToggle
                      ? () => _toggleNotifications(!enabled)
                      : null,
                  trailing: CupertinoSwitch(
                    value: enabled,
                    activeTrackColor: theme.colorScheme.primary,
                    onChanged: canToggle ? _toggleNotifications : null,
                  ),
                ),
              ),
              if (schedule != null)
                _SettingsLink(
                  icon: CupertinoIcons.repeat,
                  title: '提醒频率',
                  value: schedule.frequency.label,
                  onTap: editable ? () => _pickFrequency(schedule) : null,
                ),
              if (interval)
                for (final isStart in [true, false])
                  _SettingsLink(
                    icon: isStart
                        ? CupertinoIcons.sunrise
                        : CupertinoIcons.sunset,
                    title: isStart ? '开始提醒' : '结束提醒',
                    value: _formatMinutes(
                      isStart ? schedule.start : schedule.end,
                    ),
                    onTap: editable
                        ? () => _pickBoundary(schedule, isStart: isStart)
                        : null,
                  ),
              _SettingsLink(
                icon: CupertinoIcons.clock,
                title: interval ? '截止提醒时间' : '每日及截止提醒时间',
                value: _reminderTime?.displayLabel ?? '…',
                onTap: _reminderTime != null && !busy
                    ? _pickReminderTime
                    : null,
              ),
              if (_deliveryProblem != null)
                _SettingsLink(
                  icon: CupertinoIcons.bell_slash,
                  title: '打开系统通知设置',
                  detail: _deliveryProblem,
                  onTap: busy ? null : _openNotificationSettings,
                ),
              if (!_canUseExact)
                _SettingsLink(
                  icon: CupertinoIcons.alarm,
                  title: '允许准点提醒',
                  detail: '当前按系统时间安排，提醒可能延迟',
                  onTap: busy ? null : _requestExactReminders,
                ),
            ],
          ),
          if (enabled)
            ValueListenableBuilder<String?>(
              valueListenable: ref
                  .watch(notificationServiceProvider)
                  .dueWarning,
              builder: (context, warning, _) => warning == null
                  ? const SizedBox.shrink()
                  : ListTile(
                      leading: Icon(
                        CupertinoIcons.exclamationmark_circle,
                        color: theme.colorScheme.error,
                      ),
                      title: const Text('部分截止提醒尚未安排'),
                      subtitle: Text(warning),
                    ),
            ),
          _SettingsGroup(
            title: '数据',
            footer: '备份未加密，含回收站记录。',
            children: [
              _SettingsLink(
                icon: CupertinoIcons.trash,
                title: '回收站',
                value: '保留 ${AppConstants.trashRetentionDays} 天',
                onTap: _backupBusy ? null : () => context.push('/trash'),
              ),
              _SettingsLink(
                icon: CupertinoIcons.square_arrow_up,
                title: '导出备份',
                value: '明文 JSON',
                onTap: busy ? null : () => _runBackup('导出', _exportBackup),
              ),
              _SettingsLink(
                icon: CupertinoIcons.square_arrow_down,
                title: '导入备份',
                onTap: busy ? null : () => _runBackup('导入', _importBackup),
              ),
              _SettingsLink(
                icon: CupertinoIcons.arrow_counterclockwise,
                title: '导入前副本',
                value: '最近一次',
                onTap: busy ? null : () => _runBackup('恢复', _recoverBackup),
              ),
            ],
          ),
          if (_backupBusy && ModalRoute.isCurrentOf(context) == true)
            const LinearProgressIndicator(),
          _SettingsGroup(
            title: '关于',
            children: [
              ListTile(
                leading: const Icon(CupertinoIcons.info),
                title: const Text('Memo 目标待办'),
                trailing: version == null || version.isEmpty
                    ? null
                    : Text(version, semanticsLabel: '版本 $version'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatMinutes(int minute) =>
      ReminderTime(hour: minute ~/ 60, minute: minute % 60).displayLabel;

  Future<void> _openNotificationSettings() async {
    try {
      await ref.read(notificationServiceProvider).openNotificationSettings();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请在系统设置中打开 Memo 的通知权限')));
      }
    }
  }

  Future<void> _pickFrequency(ReminderSchedule current) async {
    final value = await showModalBottomSheet<ReminderFrequency>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
          children: [
            ListTile(
              title: Text(
                '提醒频率',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              trailing: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
            ),
            for (final item in ReminderFrequency.values)
              ListTile(
                title: Text(item.label),
                selected: item == current.frequency,
                trailing: item == current.frequency
                    ? const Icon(CupertinoIcons.checkmark, size: 20)
                    : null,
                onTap: () => Navigator.pop(context, item),
              ),
          ],
        ),
      ),
    );
    if (value != null && value != current.frequency && mounted) {
      await _saveSchedule(current.copyWith(frequency: value));
    }
  }

  Future<void> _pickBoundary(
    ReminderSchedule current, {
    required bool isStart,
  }) async {
    final minute = isStart ? current.start : current.end;
    final value = await showMemoTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      helpText: isStart ? '开始提醒' : '结束提醒',
    );
    if (value == null || !mounted) return;
    final selected = value.hour * 60 + value.minute;
    await _saveSchedule(
      isStart
          ? current.copyWith(start: selected)
          : current.copyWith(end: selected),
    );
  }

  Future<void> _saveSchedule(ReminderSchedule schedule) async {
    setState(() => _changingReminder = true);
    try {
      final result = await ref
          .read(notificationServiceProvider)
          .setReminderSchedule(schedule);
      if (!mounted) return;
      if (result.isSuccess) setState(() => _schedule = schedule);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.isSuccess
                ? (_notificationsEnabled == true
                      ? _scheduleFeedback(result)
                      : '已保存，开启待办提醒后生效')
                : (result.message ?? '提醒设置更新失败'),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('提醒设置更新失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _changingReminder = false);
    }
  }

  Future<void> _pickReminderTime() async {
    final current = _reminderTime;
    if (current == null) return;

    final picked = await showMemoTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
      helpText: _schedule?.frequency == ReminderFrequency.daily
          ? '每日及截止提醒时间'
          : '截止提醒时间',
    );
    if (picked == null || !mounted) return;

    final service = ref.read(notificationServiceProvider);
    setState(() => _changingReminder = true);
    try {
      final result = await service.setReminderTime(
        ReminderTime(hour: picked.hour, minute: picked.minute),
      );
      if (!mounted) return;

      if (result.isSuccess) {
        setState(() {
          _reminderTime = ReminderTime(
            hour: picked.hour,
            minute: picked.minute,
          );
        });
        final enabled = _notificationsEnabled ?? false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              enabled ? _scheduleFeedback(result) : '已保存，开启待办提醒后生效',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('提醒时间更新失败: ${result.message}')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('提醒时间更新失败: $error')));
      }
    } finally {
      if (mounted) setState(() => _changingReminder = false);
    }
  }

  String _scheduleFeedback(NotificationScheduleResult result) {
    final next = result.next;
    if (next == null) return result.message ?? '已保存，当前没有需要间隔提醒的待办';
    final clock = TimeOfDay.fromDateTime(next).format(context);
    final warning = result.message ?? (_canUseExact ? null : '系统可能延迟投递');
    return '下次提醒：${next.month}月${next.day}日 $clock${warning == null ? '' : ' · $warning'}';
  }

  Future<void> _requestExactReminders() async {
    setState(() => _changingReminder = true);
    try {
      final result = await ref
          .read(notificationServiceProvider)
          .requestExactReminders();
      await _loadNotificationPrefs();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.isSuccess
                ? (_notificationsEnabled == true
                      ? _scheduleFeedback(result)
                      : (_canUseExact ? '已允许准点提醒' : '当前按系统时间安排，提醒可能延迟'))
                : '提醒更新失败：${result.message}',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('提醒更新失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _changingReminder = false);
    }
  }

  Future<void> _toggleNotifications(bool enabled) async {
    final service = ref.read(notificationServiceProvider);
    setState(() => _changingReminder = true);
    try {
      final result = await service.setEnabled(enabled);
      await _loadNotificationPrefs();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.isSuccess
                  ? (enabled ? _scheduleFeedback(result) : '提醒已关闭')
                  : '提醒开启失败: ${result.message}',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('提醒设置失败: $error')));
      }
    } finally {
      if (mounted) setState(() => _changingReminder = false);
    }
  }

  Future<void> _runBackup(
    String action,
    Future<String?> Function(BackupService) operation,
  ) async {
    if (_backupBusy || _changingReminder) return;
    setState(() => _backupBusy = true);
    String? message;
    try {
      message = await operation(ref.read(backupServiceProvider));
    } on BackupValidationException catch (error) {
      message = '$action失败，${error.message}';
    } on FormatException {
      message = '$action失败，请检查文件是否为完整的 Memo 备份';
    } on FileSystemException {
      message = '$action失败，请检查文件权限和可用空间';
    } catch (_) {
      message = '$action失败，请检查存储空间后重试';
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
    if (mounted && message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<String?> _exportBackup(BackupService service) async {
    final bytes = await service.exportBytes();
    if (!mounted) return null;
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: '保存备份文件',
      fileName: 'memo_backup_$timestamp.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: bytes,
    );
    if (savePath == null) return null;

    // 移动端由系统文档选择器写入 bytes；桌面端返回普通文件路径。
    if (Platform.isLinux || Platform.isMacOS || Platform.isWindows) {
      await File(savePath).writeAsBytes(bytes, flush: true);
    }
    return '备份已保存到\n$savePath';
  }

  Future<String?> _importBackup(BackupService service) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择备份文件',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.single;
    final path = file.path;
    if (path == null || path.isEmpty) return '无法读取所选文件路径';
    final preview = await service.previewFile(File(path));
    return _confirmBackup(service, preview, fileName: file.name);
  }

  Future<String?> _recoverBackup(BackupService service) async {
    final preview = await service.previewRecovery();
    if (preview == null) return '暂无副本，导入备份前会自动保存当前数据';
    return _confirmBackup(service, preview);
  }

  Future<String?> _confirmBackup(
    BackupService service,
    BackupPreview preview, {
    String? fileName,
  }) async {
    final counts = await service.currentCounts();
    if (!mounted) return null;
    final choice = await showDialog<BackupAction>(
      context: context,
      builder: (_) =>
          BackupDialog(preview: preview, current: counts, fileName: fileName),
    );
    if (choice == null || !mounted) return null;
    if (choice == BackupAction.clear) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除导入前副本？'),
          content: const Text('删除后无法用此副本恢复。本机数据和已导出的文件不受影响。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return null;
      await service.clearRecovery(preview);
      return '已删除导入前副本';
    }

    // 覆盖期间阻止继续编辑旧数据，直至视图重新加载。
    final navigator = Navigator.of(context, rootNavigator: true);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text('正在保存副本并恢复数据'),
          content: LinearProgressIndicator(),
        ),
      ),
    );
    unawaited(navigator.push(progress));
    try {
      await service.restore(preview);
      if (!mounted) return null;
      invalidateAllViews(ref);
    } finally {
      if (progress.isActive) navigator.removeRoute(progress);
    }

    // 数据事务已提交，后续提醒失败不能提示用户再次覆盖。
    final success = preview.isRecovery ? '已恢复导入前副本' : '导入成功，可在「导入前副本」中恢复原数据';
    try {
      final notifications = ref.read(notificationServiceProvider);
      await _loadNotificationPrefs();
      final result = await notifications.rescheduleAll();
      if (!result.isSuccess) {
        return '$success。提醒更新失败，${result.message ?? "请检查提醒设置"}';
      }
      return result.message == null ? success : '$success。${result.message}';
    } catch (_) {
      return '$success。提醒更新失败，请检查提醒设置';
    }
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({
    required this.title,
    required this.children,
    this.footer,
  });

  final String title;
  final List<Widget> children;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(title, style: caption),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTileTheme.merge(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              minTileHeight: 52,
              horizontalTitleGap: 12,
              minLeadingWidth: 22,
              iconColor: colors.primary,
              titleTextStyle: theme.textTheme.bodyLarge,
              leadingAndTrailingTextStyle: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
              child: IconTheme.merge(
                data: const IconThemeData(size: 21),
                child: Column(
                  children: [
                    for (var i = 0; i < children.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, thickness: 0.5, indent: 50),
                      children[i],
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(footer!, style: caption),
            ),
        ],
      ),
    );
  }
}

class _SettingsLink extends StatelessWidget {
  const _SettingsLink({
    required this.icon,
    required this.title,
    required this.onTap,
    this.value,
    this.detail,
  });

  final IconData icon;
  final String title;
  final VoidCallback? onTap;
  final String? value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(icon),
      title: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(title),
          if (value != null)
            Text(
              value!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      subtitle: detail == null ? null : Text(detail!),
      trailing: Icon(
        CupertinoIcons.chevron_right,
        size: 15,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      enabled: onTap != null,
      onTap: onTap,
    );
  }
}
