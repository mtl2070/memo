import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/core/theme.dart';
import 'package:memo_app/widgets/memo_picker.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    VoidCallback Function(BuildContext) callback,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: callback(context),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('日期滚轮限制在允许的区间内，确认取本地日期，取消不提交', (tester) async {
    final dates = <DateTime?>[];
    await open(
      tester,
      (context) => () async {
        dates.add(
          await showMemoDatePicker(
            context: context,
            initialDate: DateTime(2024, 3, 1, 10),
            firstDate: DateTime(2024, 2, 28, 11),
            lastDate: DateTime(2024, 2, 29, 18),
            helpText: '开始日期',
          ),
        );
      },
    );
    final picker = tester.widget<CupertinoDatePicker>(
      find.byType(CupertinoDatePicker),
    );
    expect(picker.minimumDate, DateTime(2024, 2, 28));
    expect(picker.maximumDate, DateTime(2024, 2, 29));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(dates, [DateTime(2024, 2, 29)]);
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(dates, [DateTime(2024, 2, 29), null]);
  });

  testWidgets('时间滚轮使用 24 小时制，只在确认后提交调整后的分钟', (tester) async {
    TimeOfDay? time;
    await open(
      tester,
      (context) => () async {
        time = await showMemoTimePicker(
          context: context,
          initialTime: const TimeOfDay(hour: 21, minute: 14),
        );
      },
    );
    final picker = tester.widget<CupertinoDatePicker>(
      find.byType(CupertinoDatePicker),
    );
    expect(picker.use24hFormat, isTrue);
    await tester.drag(find.byType(CupertinoPicker).last, const Offset(0, -70));
    await tester.pumpAndSettle();
    expect(time, isNull);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(time?.hour, 21);
    expect(time?.minute, isNot(14));
  });
}
