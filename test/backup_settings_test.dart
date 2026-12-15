import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/database/database_helper.dart';
import 'package:memo_app/providers/providers.dart';
import 'package:memo_app/screens/settings/settings_screen.dart';
import 'package:memo_app/services/backup_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Picker extends FilePicker {
  int requests = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    requests++;
    return FilePickerResult([
      PlatformFile(name: 'old.json', path: 'old.json', size: 123),
    ]);
  }
}

class _MemoryFile extends Fake implements File {
  _MemoryFile(this.bytes);
  final Uint8List bytes;

  @override
  Future<int> length() async => bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => bytes;
}

class _Backups extends BackupService {
  _Backups() : super(DatabaseHelper.forTesting(':memory:'));
  int restores = 0;
  bool valid = true;

  @override
  Future<BackupPreview> previewFile(File file) {
    final json = {
      'version': '2.2',
      'exportedAt': '2026-11-08T15:22:00',
      'goals': [],
      'phases': [],
      if (valid) 'tasks': [],
      'taskTags': [],
      'taskTagLinks': [],
      'habitTasks': [],
      'habitCompletions': [],
    };
    return super.previewFile(_MemoryFile(utf8.encode(jsonEncode(json))));
  }

  @override
  Future<Map<String, int>> currentCounts() async => {
    'goals': 1,
    'tasks': 42,
    'habitTasks': 2,
    'habitCompletions': 3,
    'focusHistory': 4,
  };

  @override
  Future<void> restore(BackupPreview preview) async {
    restores++;
  }
}

void main() {
  testWidgets('选择文件后才显示时间和对比，取消或校验失败不覆盖，确认后仅恢复一次', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Memo',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final picker = _Picker();
    FilePicker.platform = picker;
    final backups = _Backups();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [backupServiceProvider.overrideWithValue(backups)],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.text('导入备份');
    await tester.scrollUntilVisible(entry, 120);
    Future<void> choose() async {
      await tester.tap(entry);
      await tester.pumpAndSettle();
    }

    await choose();
    expect(picker.requests, 1);
    expect(find.text('old.json'), findsOneWidget);
    expect(find.textContaining('2026-11-08 15:22'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.textContaining('清空本机'), findsOneWidget);
    expect(find.textContaining('保留本机设置'), findsOneWidget);
    expect(backups.restores, 0);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(backups.restores, 0);
    backups.valid = false;
    await choose();
    expect(find.textContaining('备份缺少有效的 tasks'), findsOneWidget);
    expect(find.text('覆盖并导入'), findsNothing);
    expect(backups.restores, 0);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    backups.valid = true;
    await choose();
    await tester.tap(find.text('覆盖并导入'));
    await tester.pumpAndSettle();
    expect(backups.restores, 1);
    expect(find.textContaining('导入成功'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
