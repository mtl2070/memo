import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter/material.dart';

Future<DateTime?> showMemoDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String? helpText,
}) {
  final first = DateUtils.dateOnly(firstDate);
  final last = DateUtils.dateOnly(lastDate);
  final date = DateUtils.dateOnly(initialDate);
  final initial = date.isBefore(first)
      ? first
      : date.isAfter(last)
      ? last
      : date;
  return _showPicker(
    context,
    title: helpText ?? '日期',
    initial: initial,
    picker: (onChange) => CupertinoDatePicker(
      mode: CupertinoDatePickerMode.date,
      initialDateTime: initial,
      minimumDate: first,
      maximumDate: last,
      minimumYear: first.year,
      maximumYear: last.year,
      onDateTimeChanged: (value) => onChange(DateUtils.dateOnly(value)),
    ),
  );
}

Future<TimeOfDay?> showMemoTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String? helpText,
}) => _showPicker(
  context,
  title: helpText ?? '时间',
  initial: initialTime,
  picker: (onChange) => CupertinoDatePicker(
    mode: CupertinoDatePickerMode.time,
    use24hFormat: true,
    initialDateTime: DateTime(2000, 1, 1, initialTime.hour, initialTime.minute),
    onDateTimeChanged: (value) => onChange(TimeOfDay.fromDateTime(value)),
  ),
);

Future<T?> _showPicker<T>(
  BuildContext context, {
  required String title,
  required T initial,
  required Widget Function(ValueChanged<T>) picker,
}) {
  var value = initial;
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: false,
    builder: (context) => SafeArea(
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
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, value),
                  child: const Text('确定'),
                ),
              ],
            ),
          ),
          Flexible(
            child: SizedBox(
              height: 224,
              child: picker((selected) => value = selected),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
