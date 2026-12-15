import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memo_app/database/windows_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory root;
  late String legacy;
  late String target;
  late OpenDatabaseOptions options;
  final factory = databaseFactoryFfi;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('memo_migration_');
    legacy = p.join(root.path, '旧目录', 'memo_app.db');
    target = p.join(root.path, "Memo's data", 'memo_app.db');
    options = OpenDatabaseOptions(
      version: 2,
      onCreate: (db, _) => db.execute('CREATE TABLE notes(title TEXT)'),
      onUpgrade: (db, _, _) => db.execute('ALTER TABLE notes ADD note TEXT'),
    );
  });

  tearDown(() => root.delete(recursive: true));

  Future<Database> launch({String? oldPath}) => openWindowsDatabase(
    targetPath: target,
    legacyPath: oldPath ?? legacy,
    factory: factory,
    options: options,
  );

  test(
    'migration includes committed WAL rows and upgrades only the copy',
    () async {
      final old = await factory.openDatabase(legacy);
      addTearDown(old.close);
      await old.rawQuery('PRAGMA journal_mode = WAL');
      await old.rawQuery('PRAGMA wal_autocheckpoint = 0');
      await old.execute('CREATE TABLE notes(title TEXT)');
      await old.setVersion(1);
      await old.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      final oldBytes = await File(legacy).readAsBytes();
      await old.insert('notes', {'title': '仅在日志中的待办'});
      expect(await File(legacy).readAsBytes(), oldBytes);
      expect(await File('$legacy-wal').length(), greaterThan(0));

      final migrated = await launch();
      addTearDown(migrated.close);
      expect(migrated.path, target);
      expect(await migrated.query('notes'), [
        {'title': '仅在日志中的待办', 'note': null},
      ]);
      expect(await migrated.getVersion(), 2);
      expect(await old.getVersion(), 1);
      expect(await old.query('notes'), [
        {'title': '仅在日志中的待办'},
      ]);
      expect(await File(legacy).readAsBytes(), oldBytes);
    },
  );

  test(
    'concurrent first launches share a fresh database across restarts',
    () async {
      final creating = Completer<void>();
      final finishCreation = Completer<void>();
      var creations = 0;
      options = OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) async {
          if (++creations == 1) {
            creating.complete();
            await finishCreation.future;
          }
          await db.execute('CREATE TABLE notes(title TEXT)');
        },
      );
      final first = launch();
      await creating.future;
      final second = launch();
      final visibleDuringCreation = await File(target).exists();
      finishCreation.complete();
      final handles = await Future.wait([first, second]);
      expect(visibleDuringCreation, isFalse);
      expect(creations, 1);
      await handles.first.insert('notes', {'title': '新目录中的待办'});
      expect(await handles.last.query('notes'), [
        {'title': '新目录中的待办'},
      ]);
      for (final db in handles.toSet()) {
        await db.close();
      }
      expect(await File(legacy).exists(), isFalse);

      final otherLegacy = File(p.join(root.path, '另一个工作目录', 'memo_app.db'));
      await otherLegacy.parent.create(recursive: true);
      await otherLegacy.writeAsString('另一个工作目录中的旧文件');
      final reopened = await launch(oldPath: otherLegacy.path);
      addTearDown(reopened.close);
      expect(await reopened.query('notes'), [
        {'title': '新目录中的待办'},
      ]);
      expect(await otherLegacy.readAsString(), '另一个工作目录中的旧文件');
    },
    skip: !Platform.isWindows,
  );

  test('failed upgrade keeps original data and allows retry', () async {
    final old = await factory.openDatabase(legacy);
    await old.execute('CREATE TABLE original(value TEXT)');
    await old.insert('original', {'value': '保留的数据'});
    await old.setVersion(1);
    await old.close();
    final originalBytes = await File(legacy).readAsBytes();

    await expectLater(launch(), throwsA(isA<DatabaseException>()));
    expect(await File(target).exists(), isFalse);
    expect(await File(legacy).readAsBytes(), originalBytes);

    options = OpenDatabaseOptions(version: 1);
    final migrated = await launch();
    addTearDown(migrated.close);
    expect(migrated.path, target);
    expect(await migrated.query('original'), [
      {'value': '保留的数据'},
    ]);
  });

  test(
    'an unreadable SQLite file cannot be replaced by an empty database',
    () async {
      final file = File(legacy);
      await file.parent.create(recursive: true);
      await file.writeAsString('已有但损坏的 SQLite 文件');
      await expectLater(launch(), throwsA(isA<DatabaseException>()));
      expect(await File(target).exists(), isFalse);
      expect(await file.readAsString(), '已有但损坏的 SQLite 文件');
    },
  );

  test(
    'a legacy path that cannot be opened prevents fresh initialization',
    () async {
      await Directory(legacy).create(recursive: true);
      await expectLater(
        launch().then((db) => db.close()),
        throwsA(isA<FileSystemException>()),
      );
      expect(await File(target).exists(), isFalse);
      expect(await Directory(legacy).exists(), isTrue);
    },
  );
}
