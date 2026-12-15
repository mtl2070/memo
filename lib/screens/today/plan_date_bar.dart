import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../utils/date_utils.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_picker.dart';

class PlanDateBar extends StatelessWidget {
  const PlanDateBar({
    super.key,
    required this.today,
    required this.date,
    required this.onDateChanged,
    required this.onNow,
    required this.actions,
  });

  final String today;
  final String date;
  final ValueChanged<String> onDateChanged;
  final VoidCallback onNow;
  final List<(IconData, String, VoidCallback)> actions;

  static final _first = DateTime(1900);
  static final _last = DateTime(2200, 12, 31);

  Future<void> _pick(BuildContext context, DateTime selected) async {
    final picked = await showMemoDatePicker(
      context: context,
      initialDate: selected,
      firstDate: _first,
      lastDate: _last,
    );
    if (context.mounted && picked != null) {
      onDateChanged(DateUtilsHelper.todayString(picked));
    }
  }

  Widget _moreActions() => PopupMenuButton<VoidCallback>(
    tooltip: '更多操作',
    icon: const Icon(CupertinoIcons.ellipsis),
    position: PopupMenuPosition.under,
    onSelected: (action) => action(),
    itemBuilder: (context) => [
      for (final (icon, label, action) in actions)
        PopupMenuItem(
          value: action,
          child: Row(
            children: [
              Expanded(child: Text(label)),
              const SizedBox(width: 12),
              Icon(icon, size: 20),
            ],
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final selected = DateTime.parse(date);
    final label = selected.year != DateTime.parse(today).year
        ? DateUtilsHelper.formatDisplay(date)
        : DateUtilsHelper.formatMonthDay(date);

    Widget arrow(int offset) {
      final next = DateUtils.addDaysToDate(selected, offset);
      return MemoAppBar.action(
        icon: offset < 0
            ? CupertinoIcons.chevron_left
            : CupertinoIcons.chevron_right,
        tooltip: offset < 0 ? '前一天' : '后一天',
        onPressed: next.isBefore(_first) || next.isAfter(_last)
            ? null
            : () => onDateChanged(DateUtilsHelper.todayString(next)),
      );
    }

    final dateButton = Tooltip(
      message: '选择规划日期',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _pick(context, selected),
        child: SizedBox(
          height: 44,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, maxLines: 1),
          ),
        ),
      ),
    );

    return AppBar(
      automaticallyImplyLeading: false,
      leadingWidth: 44,
      titleSpacing: 0,
      centerTitle: true,
      leading: MemoAppBar.action(
        icon: CupertinoIcons.location,
        tooltip: '回到现在',
        onPressed: date == today ? onNow : () => onDateChanged(today),
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          arrow(-1),
          Flexible(child: dateButton),
          arrow(1),
        ],
      ),
      actions: [SizedBox(width: 44, child: _moreActions())],
    );
  }
}
