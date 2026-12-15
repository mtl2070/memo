import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String windowsDatabasePath() {
  final base = Platform.environment['LOCALAPPDATA'];
  if (base == null || !p.windows.isAbsolute(base)) {
    throw StateError('无法定位 Windows 本地应用数据目录（LOCALAPPDATA）');
  }
  return p.windows.join(base, 'Memo', 'memo_app.db');
}

Future<Database> openWindowsDatabase({
  required String targetPath,
  required String legacyPath,
  required DatabaseFactory factory,
  required OpenDatabaseOptions options,
}) async {
  final target = File(targetPath);
  if (!await _existsOrThrow(target)) {
    await target.parent.create(recursive: true);
    // Keep the lock file in place so every process locks the same file.
    final lock = await File('$targetPath.lock').open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      if (!await _existsOrThrow(target)) {
        await _prepareDatabase(target, File(legacyPath), factory, options);
      }
    } finally {
      await lock.close();
    }
  }
  return factory.openDatabase(targetPath, options: options);
}

// File.exists() also returns false for access errors. Only a missing database
// should allow initialization of a new one.
Future<bool> _existsOrThrow(File file) async {
  try {
    final handle = await file.open();
    await handle.close();
    return true;
  } on PathNotFoundException {
    return false;
  }
}

Future<void> _prepareDatabase(
  File target,
  File legacy,
  DatabaseFactory factory,
  OpenDatabaseOptions options,
) async {
  final staging = await target.parent.createTemp('memo-migration-');
  try {
    final snapshot = File(p.join(staging.path, 'memo_app.db'));
    if (await _existsOrThrow(legacy)) {
      final source = await factory.openDatabase(
        legacy.path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      try {
        // SQLite includes committed WAL pages in this consistent snapshot.
        await source.execute('VACUUM INTO ?', [snapshot.path]);
      } finally {
        await source.close();
      }
    }
    // Finish schema creation/upgrades before the stable path becomes visible.
    final stagedDb = await factory.openDatabase(
      snapshot.path,
      options: options,
    );
    try {
      final check = await stagedDb.rawQuery('PRAGMA quick_check');
      if (check.length != 1 || check.single.values.single != 'ok') {
        throw StateError('Windows 数据库迁移校验失败');
      }
    } finally {
      await stagedDb.close();
    }
    await snapshot.rename(target.path);
  } finally {
    await staging.delete(recursive: true);
  }
}
