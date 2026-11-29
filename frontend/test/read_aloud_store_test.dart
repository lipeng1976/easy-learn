import 'package:easy_learn_app/models/read_aloud_model.dart';
import 'package:easy_learn_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/db_test_helper.dart';

/// 朗读记录的**存储行为**判据（真 SQLite）。
///
/// 这里压的是那次真实缺陷：孩子重读同一篇，第二条永远进不去。
/// 模型层的键口径、迁移层的索引属性、仓储层的幂等，三处任一写错
/// 都会表现成同一句话 —— 「只有第一条记录」，而且不报错。
///
/// 用真库而不是假对象：本次缺陷的根因就是**数据库约束**，
/// 假仓库证明不了它已经撤掉。
ReadAloudLog _log(
  String id, {
  String? dedupe,
  int points = 5,
  String submittedAt = '2026-11-29T09:30:00',
}) =>
    ReadAloudLog(
      id: id,
      studentId: 'stu_1',
      subject: '英语',
      durationSec: 200,
      startedAt: submittedAt,
      submittedAt: submittedAt,
      basePoints: 5,
      points: points,
      dedupeKey: dedupe ?? 'stu_1|20261129|英语|self|093000',
    );

void main() {
  test('同一天同一篇写两次 = 两条记录', () async {
    final dir = await createIsolatedTestDir('easy_learn_ra_');
    addTearDown(() => tearDownTestDatabase(dir));
    pointPathProviderTo(dir);
    await DatabaseService.resetForTesting();

    final a = await DatabaseService.instance.saveReadAloudLog(_log('ra_1'));
    final b = await DatabaseService.instance.saveReadAloudLog(
      _log('ra_2',
          dedupe: 'stu_1|20261129|英语|self|093100',
          submittedAt: '2026-11-29T09:31:00'),
    );
    expect(a.saved, isTrue);
    expect(b.saved, isTrue);

    final logs = await DatabaseService.instance.queryReadAloudLogs('stu_1');
    expect(logs.length, 2);
    // 降序：最新的在前，界面第一眼看到的是刚读的那次。
    expect(logs.first.id, 'ra_2');
  });

  test('同一次提交重发（同 id）只写一条，并标出重复', () async {
    final dir = await createIsolatedTestDir('easy_learn_ra_');
    addTearDown(() => tearDownTestDatabase(dir));
    pointPathProviderTo(dir);
    await DatabaseService.resetForTesting();

    await DatabaseService.instance.saveReadAloudLog(_log('ra_1'));
    final again = await DatabaseService.instance.saveReadAloudLog(_log('ra_1'));

    expect(again.saved, isTrue);
    expect(again.duplicated, isTrue);
    final logs = await DatabaseService.instance.queryReadAloudLogs('stu_1');
    expect(logs.length, 1);
  });

  test('删除：删掉后就查不到；再删一次返回 false', () async {
    final dir = await createIsolatedTestDir('easy_learn_ra_');
    addTearDown(() => tearDownTestDatabase(dir));
    pointPathProviderTo(dir);
    await DatabaseService.resetForTesting();

    await DatabaseService.instance.saveReadAloudLog(_log('ra_1'));
    expect(await DatabaseService.instance.deleteReadAloudLog('ra_1'), isTrue);
    expect(await DatabaseService.instance.queryReadAloudLogs('stu_1'), isEmpty);
    // 第二次删除必须是 false，界面才能说「这条可能已经被删掉了」，
    // 而不是把一次空操作报成成功。
    expect(await DatabaseService.instance.deleteReadAloudLog('ra_1'), isFalse);
  });

  test('v34 旧库升级：唯一索引被撤掉，同 dedupeKey 的第二条能写进去', () async {
    final dir = await createIsolatedTestDir('easy_learn_ra_v34_');
    addTearDown(() => tearDownTestDatabase(dir));
    pointPathProviderTo(dir);
    await DatabaseService.resetForTesting();

    // 造一个 v34 的库：表 + **UNIQUE** 索引，正是导致「只有第一条」的那个。
    final legacy = await databaseFactory.openDatabase(
      testDatabasePath(dir),
      options: OpenDatabaseOptions(
        version: 34,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE read_aloud_log (
              id TEXT PRIMARY KEY,
              studentId TEXT NOT NULL DEFAULT '',
              subject TEXT NOT NULL DEFAULT '英语',
              materialType TEXT NOT NULL DEFAULT 'self',
              materialId TEXT NOT NULL DEFAULT '',
              materialTitle TEXT NOT NULL DEFAULT '自备素材',
              durationSec INTEGER NOT NULL DEFAULT 0,
              audioPath TEXT NOT NULL DEFAULT '',
              remoteKey TEXT NOT NULL DEFAULT '',
              basePoints INTEGER NOT NULL DEFAULT 5,
              points INTEGER NOT NULL DEFAULT 0,
              startedAt TEXT NOT NULL DEFAULT '',
              submittedAt TEXT NOT NULL DEFAULT '',
              dedupeKey TEXT NOT NULL DEFAULT ''
            )
          ''');
          await db.execute('''
            CREATE UNIQUE INDEX idx_read_aloud_dedupe
              ON read_aloud_log(dedupeKey)
          ''');
          await db.insert('read_aloud_log', _log('ra_old').toMap());
        },
      ),
    );
    await legacy.close();

    // 用应用的连接打开 → 触发 onUpgrade(34 → 35)。
    final second = await DatabaseService.instance.saveReadAloudLog(
      _log('ra_new', submittedAt: '2026-11-29T09:31:00'),
    );
    expect(second.saved, isTrue, reason: '唯一索引没撤掉的话这里会抛约束冲突');

    final logs = await DatabaseService.instance.queryReadAloudLogs('stu_1');
    expect(logs.length, 2);
  });
}
