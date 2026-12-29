import 'package:easy_learn_app/pet/data/skills.dart';
import 'package:easy_learn_app/pet/domain/event_bus.dart';
import 'package:easy_learn_app/pet/domain/pet_controller.dart';
import 'package:easy_learn_app/pet/domain/points_ledger.dart';
import 'package:easy_learn_app/pet/models/pet_ledger_entry.dart';
import 'package:easy_learn_app/services/local_database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/db_test_helper.dart';

/// 真实 SQLite 持久化验收：页面层测试都用假仓库，这里补上「落库那一侧」。
///
/// 1. 老库（v35，没有宠物表）升级到 v40 时必须建出 pet_state / pet_ledger
///    （v36 建表 → v37 主键迁移 → v38 ALTER 补 lastBonusDay → v39 宠物正名
///    → v40 清空本地宠物缓存，五条升级分支一条不落），且 v38 新列真实存在；
/// 2. v38 老库（「猫小九」旧名行）升到 v40 后本地行被清空（不再显示本地旧数据）；
/// 3. v39 老库（本机领养过两只 + 鱼干流水）升到 v40 后 pet_state / pet_ledger
///    全部清空（用户 2026-12-26 要求清本机 SQLite，云端为准）；
/// 4. 用真实的 LocalDatabaseService 当 PetRepository 走一遍必杀技解锁：
///    扣鱼干流水落进 pet_ledger、解锁状态写回 pet_state，重读还在。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('v35 老库升级 v40 建出宠物两张表，解锁必杀技真实落库可重读', () async {
    // 积分扣减流水判据按「未放开」口径钉住；放开开关另由 widget 判据覆盖。
    PetController.kAllSkillsUnlocked = false;
    addTearDown(() => PetController.kAllSkillsUnlocked = true);
    final dir = await createIsolatedTestDir('easy_learn_v35_');
    pointPathProviderTo(dir);
    await LocalDatabaseService.resetForTesting();

    // 造一个 v35 老库（只占版本号，v36/v37/v38/v39/v40 升级分支建宠物表、
    // 扩多行主键、补 lastBonusDay 列、刷旧宠物名、清空本地缓存）
    final legacy = await databaseFactory.openDatabase(
      testDatabasePath(dir),
      options: OpenDatabaseOptions(
        version: 35,
        onCreate: (db, version) async {
          await db.execute('CREATE TABLE legacy_marker (id TEXT PRIMARY KEY)');
        },
      ),
    );
    await legacy.close();

    final db = await LocalDatabaseService.instance.database;
    expect(await db.getVersion(), 40, reason: '应升级到 v40');
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name IN ('pet_state','pet_ledger')",
    );
    expect(tables.map((r) => r['name']).toSet(), {'pet_state', 'pet_ledger'},
        reason: '老库升级后必须补出宠物两张表');
    // v38 新列必须真实存在：老表（v37 之前）没有 lastBonusDay，
    // 它只能由 oldVersion < 38 的 ALTER 补上 —— 直接查列验证升级路径。
    final cols = await db.rawQuery('PRAGMA table_info(pet_state)');
    expect(
      cols.map((c) => c['name']).toSet().contains('lastBonusDay'),
      isTrue,
      reason: 'v38 升级必须给老库补出 lastBonusDay 列（加成守卫）',
    );

    final repo = LocalDatabaseService.instance;
    await repo.insertPetLedger(const PetLedgerEntry(
      id: 'seed_fish',
      studentId: 'stu_real',
      type: 'welcome',
      wallet: 'fish',
      amount: 500,
      toWallet: 'fish',
      createdAt: '2026-01-01T00:00:00.000',
    ));

    final ledger = PointsLedger(repository: repo, studentId: () => 'stu_real');
    await ledger.reload();
    expect(ledger.fish.value, 500, reason: '鱼干余额从真实流水求和');

    final pet = PetController(
      ledger: ledger,
      bus: PetEventBus(),
      repository: repo,
      studentId: () => 'stu_real',
    );
    pet.petAdopted.value = true;

    final skill = skills.firstWhere((s) => s.id == 2);
    expect(await pet.unlockSkill(skill), isTrue, reason: '解锁不应抛异常/被拒');
    expect(pet.unlockedSkillIds.contains(2), isTrue);
    expect(ledger.fish.value, 400, reason: '500 - 100（后台统一规则）');

    final rows = await repo.queryPetLedger('stu_real');
    final skillRows = rows.where((e) => e.type == 'skill').toList();
    expect(skillRows.length, 1);
    expect(skillRows.single.wallet, 'fish');
    expect(skillRows.single.amount, -100);

    final state = await repo.queryPetState('stu_real');
    expect(state, isNotNull);
    expect(state!.adopted, isTrue);
    expect(state.unlockedSkillIdSet.contains(2), isTrue);

    await LocalDatabaseService.resetForTesting();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('v38 老库升 v40：本地旧名行随 v40 清空一起消失（不再显示本地旧数据）', () async {
    final dir = await createIsolatedTestDir('easy_learn_v38_');
    pointPathProviderTo(dir);
    await LocalDatabaseService.resetForTesting();

    final legacy = await databaseFactory.openDatabase(
      testDatabasePath(dir),
      options: OpenDatabaseOptions(
        version: 38,
        onCreate: (db, version) async {
          // v38 形状的 pet_state（含 lastBonusDay）：升级先跑 v39 UPDATE
          // （不能因缺列报错），再跑 v40 清空。
          await db.execute('''
            CREATE TABLE pet_state (
              studentId TEXT NOT NULL,
              petId TEXT NOT NULL DEFAULT 'cat',
              adopted INTEGER NOT NULL DEFAULT 0,
              petName TEXT NOT NULL DEFAULT '猫小九',
              intimacy INTEGER NOT NULL DEFAULT 0,
              adoptedAt TEXT NOT NULL DEFAULT '',
              outfitId TEXT NOT NULL DEFAULT 'S0',
              ownedOutfits TEXT NOT NULL DEFAULT 'S0',
              unlockedSkillIds TEXT NOT NULL DEFAULT '1',
              skillNamesJson TEXT NOT NULL DEFAULT '{}',
              previousNamesJson TEXT NOT NULL DEFAULT '{}',
              lastFeedItem TEXT NOT NULL DEFAULT '',
              consecutiveSameFood INTEGER NOT NULL DEFAULT 0,
              lastFeedDay TEXT NOT NULL DEFAULT '',
              lastBonusDay TEXT NOT NULL DEFAULT '',
              dailyPetCount INTEGER NOT NULL DEFAULT 0,
              dailyQuotaDate TEXT NOT NULL DEFAULT '',
              dailyQuotaUsed INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (studentId, petId)
            )
          ''');
          await db.insert('pet_state', {
            'studentId': 'stu_old',
            'petId': 'cat',
            'petName': '猫小九',
          });
          await db.insert('pet_state', {
            'studentId': 'stu_custom',
            'petId': 'cat',
            'petName': '咪咪',
          });
        },
      ),
    );
    await legacy.close();

    final db = await LocalDatabaseService.instance.database;
    expect(await db.getVersion(), 40, reason: '应升级到 v40');
    final rows = await db.query('pet_state');
    expect(rows, isEmpty,
        reason: 'v40 起本地宠物缓存升级即清空，由云端重建');

    await LocalDatabaseService.resetForTesting();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('v39 老库升 v40：两只宠物行与鱼干流水全部清掉', () async {
    final dir = await createIsolatedTestDir('easy_learn_v39_');
    pointPathProviderTo(dir);
    await LocalDatabaseService.resetForTesting();

    final legacy = await databaseFactory.openDatabase(
      testDatabasePath(dir),
      options: OpenDatabaseOptions(
        version: 39,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE pet_state (
              studentId TEXT NOT NULL,
              petId TEXT NOT NULL DEFAULT 'cat',
              adopted INTEGER NOT NULL DEFAULT 0,
              petName TEXT NOT NULL DEFAULT '猫玲薇',
              intimacy INTEGER NOT NULL DEFAULT 0,
              adoptedAt TEXT NOT NULL DEFAULT '',
              outfitId TEXT NOT NULL DEFAULT 'S0',
              ownedOutfits TEXT NOT NULL DEFAULT 'S0',
              unlockedSkillIds TEXT NOT NULL DEFAULT '1',
              skillNamesJson TEXT NOT NULL DEFAULT '{}',
              previousNamesJson TEXT NOT NULL DEFAULT '{}',
              lastFeedItem TEXT NOT NULL DEFAULT '',
              consecutiveSameFood INTEGER NOT NULL DEFAULT 0,
              lastFeedDay TEXT NOT NULL DEFAULT '',
              lastBonusDay TEXT NOT NULL DEFAULT '',
              dailyPetCount INTEGER NOT NULL DEFAULT 0,
              dailyQuotaDate TEXT NOT NULL DEFAULT '',
              dailyQuotaUsed INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (studentId, petId)
            )
          ''');
          await db.execute('''
            CREATE TABLE pet_ledger (
              id TEXT PRIMARY KEY,
              studentId TEXT NOT NULL,
              type TEXT NOT NULL DEFAULT '',
              wallet TEXT NOT NULL DEFAULT '',
              amount INTEGER NOT NULL DEFAULT 0,
              fromWallet TEXT,
              toWallet TEXT,
              rate INTEGER,
              dailyQuotaUsed INTEGER,
              createdAt TEXT NOT NULL DEFAULT ''
            )
          ''');
          await db.insert('pet_state', {
            'studentId': 'stu_two',
            'petId': 'cat',
            'adopted': 1,
            'petName': '猫玲薇',
          });
          await db.insert('pet_state', {
            'studentId': 'stu_two',
            'petId': 'ice',
            'adopted': 1,
            'petName': '冰雪玲薇',
          });
          await db.insert('pet_ledger', {
            'id': 'pf_1',
            'studentId': 'stu_two',
            'type': 'feed',
            'wallet': 'fish',
            'amount': -5,
            'createdAt': '2026-12-26T09:00:00.000',
          });
        },
      ),
    );
    await legacy.close();

    final db = await LocalDatabaseService.instance.database;
    expect(await db.getVersion(), 40, reason: '应升级到 v40');
    expect(await db.query('pet_state'), isEmpty,
        reason: '本机 SQLite 里两只宠物的旧行必须清掉');
    expect(await db.query('pet_ledger'), isEmpty,
        reason: '本机 SQLite 里鱼干流水旧行必须清掉');

    await LocalDatabaseService.resetForTesting();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
}
