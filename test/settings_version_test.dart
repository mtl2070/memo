import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/screens/settings/settings_screen.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('设置页关于显示已安装应用的版本名，省略构建号', (tester) async {
    SharedPreferences.setMockInitialValues({});
    for (final (version, buildNumber) in [('2.4.8', '801'), ('3.1.7', '902')]) {
      PackageInfo.setMockInitialValues(
        appName: 'Memo',
        packageName: 'com.memo.memo_app',
        version: version,
        buildNumber: buildNumber,
        buildSignature: '',
      );
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(version),
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final about = find.widgetWithText(ListTile, 'Memo 目标待办');
      await tester.scrollUntilVisible(about, 240);
      expect(
        find.descendant(of: about, matching: find.textContaining(version)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: about, matching: find.textContaining(buildNumber)),
        findsNothing,
      );
    }
  });
}
