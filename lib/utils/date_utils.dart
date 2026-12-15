import 'package:intl/intl.dart';

class DateUtilsHelper {
  static String todayString([DateTime? date]) {
    final d = date ?? DateTime.now();
    return DateFormat('yyyy-MM-dd').format(d);
  }

  static int weekdayNumber([DateTime? date]) {
    return (date ?? DateTime.now()).weekday;
  }

  static String formatDisplay(String? isoDate, {bool omitCurrentYear = false}) {
    if (isoDate == null || isoDate.isEmpty) return '未设置';
    try {
      final parsed = DateTime.parse(isoDate);
      final pattern = omitCurrentYear && parsed.year == DateTime.now().year
          ? 'M月d日'
          : 'yyyy年M月d日';
      return DateFormat(pattern).format(parsed);
    } catch (_) {
      return isoDate;
    }
  }

  static String formatMonthDay(String? isoDate) {
    if (isoDate == null || isoDate.isEmpty) return '今日';
    try {
      final parsed = DateTime.parse(isoDate);
      return DateFormat('M月d日').format(parsed);
    } catch (_) {
      return isoDate;
    }
  }

  static String formatDateTime(int millis, {bool includeSeconds = false}) {
    return DateFormat(
      includeSeconds ? 'yyyy-MM-dd HH:mm:ss' : 'yyyy-MM-dd HH:mm',
    ).format(DateTime.fromMillisecondsSinceEpoch(millis));
  }
}
