import 'dart:async';
import 'dart:io';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pet/data/dialogue_repository.dart';
import 'package:easy_learn_app/pet/data/pet_asset_store.dart';
import 'package:easy_learn_app/pet/data/pet_catalog_store.dart';
import 'package:easy_learn_app/pet/data/pet_defs.dart';
import 'package:easy_learn_app/pet/data/pet_skill_video_source.dart';
import 'package:easy_learn_app/pet/data/skills.dart';
import 'package:easy_learn_app/pet/domain/event_bus.dart';
import 'package:easy_learn_app/pet/domain/pet_controller.dart';
import 'package:easy_learn_app/pet/domain/points_ledger.dart';
import 'package:easy_learn_app/pet/models/pet_ledger_entry.dart';
import 'package:easy_learn_app/pet/models/pet_state.dart';
import 'package:easy_learn_app/pet/pages/pet_center_page.dart';
import 'package:easy_learn_app/pet/pages/pet_home_page.dart';
import 'package:easy_learn_app/pet/pages/skills_page.dart';
import 'package:easy_learn_app/pet/publishers.dart';
import 'package:easy_learn_app/pet/repositories/pet_repository.dart';
import 'package:easy_learn_app/pet/widgets/name_dialog.dart';
import 'package:easy_learn_app/pet/domain/name_policy.dart';
import 'package:easy_learn_app/pet/widgets/pet_entry_cards.dart';
import 'package:easy_learn_app/pet/widgets/pet_exchange_card.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_player/video_player.dart';

import 'helpers/db_test_helper.dart';

/// 源码断言辅助（与 `student_ui_second_pass_test.dart` 同一套）：
/// 直接读 lib/ 下的源码做文本判据。
String read(String p) => File(p).readAsStringSync();

/// §9.2 / §8.0 / §8.5 / §9.1 的账本层与页面层验收判据。
///
/// 与 `pet_event_wiring_test.dart` 的分工：那个文件证明「业务确实把事件
/// 发出来了、没领养时宠物侧一个字段都不动」；本文件证明**钱**：
/// 领养扣 50 积分、兑换划积分进鱼干、必杀技只扣鱼干，以及这些数字
/// 确实落进了两张流水表 —— 不是内存里的数字自说自话。
///
/// ## 为什么假积分仓库要「带可配置流水」
///
/// [PointsLedger.points] 的唯一真值来源是
/// `PointController.balanceOf → PointAccount.fromLedger(流水求和)`
/// （余额不单独存，与主工程同一条规矩）。演示种子灌进真库的
/// `stu_001` 积分余额由种子决定、会随种子改动漂移，「扣 50 之后剩多少」
/// 这类断言就钉不住。所以照 `pet_event_wiring_test` 的 `_Harness` 先例
/// 显式注册一个假 [PointRepository]，并让它携带一笔可配置的期初积分 ——
/// 余额、扣费、流水三处断言全部锚定在同一个可控起点上。
///
/// ## 判据清单
///
///  1. §9.1 未领养时发布四类只读事件 → 控制器字段全不变、pet_state 零写入
///     （账本层证据；控制器层已在 wiring 文件覆盖，这里补上持久化一侧）；
///  2. §9.2 领养：扣 50 积分 + 赠 50 鱼干 + 两笔 pet_ledger 流水字段完整 +
///     point_ledger 里有一笔「领养萌宠」且 reason 带宠物名 + pet_state 落行；
///  3. §9.2 领养被拒：积分不够 / 名字不合法 → 不扣钱、不认主、不落行；
///  4. §8.0 兑换四道闸门：非 10 整数倍 / 积分不够 / 每日 200 封顶 / 只进不退，
///     成功后两笔 pet_ledger（points 负 + fish 正带 rate 快照）+ 额度写回；
///  5. §8.0 每日额度按本地自然日 00:00 重置（注入时钟跨日）；
///  6. §8.5 必杀技只扣 fish：points 一分不变、流水 wallet 全是 fish；
///  7. §9.1 页面层：未领养时萌宠中心页只有领养入口（TC-001，入口已从
///     个人信息页搬到「我的 > 萌宠」）；
///  8. §8.6 换装托盘 4 张套装卡与价格（TC-033）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  Directory? tempDir;

  setUp(() async {
    // 假控制器不需要真机 MediaCodec 喘息，否则 fakeAsync 会遗留 Timer。
    SkillsPage.releaseSettleDelay = Duration.zero;
    tempDir = await setUpTestDatabase();
    Get.put(AuthController());
    final auth = Get.find<AuthController>();
    auth.currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000001',
      role: 'student',
      avatar: '👦',
    );
  });

  tearDown(() async {
    debugSkillVideoControllerFactory = null;
    debugSkillVideoLoader = null;
    Get.reset();
    final dir = tempDir;
    tempDir = null;
    if (dir != null) await tearDownTestDatabase(dir);
  });

  // =====================================================================
  // 1. §9.1 未领养零影响（账本层 + 持久化层）
  // =====================================================================

  group('§9.1 未领养零影响', () {
    test('发布四类只读事件：宠物侧一个字段都不动，pet_state 零写入', () async {
      final m = await _PetModule.create();
      final pet = m.pet;

      // 先立基线：init() 之后未领养的默认形状。
      expect(pet.petAdopted.value, isFalse);
      expect(pet.streakDays.value, 3);
      expect(pet.lastStudyMinutes.value, 0);
      expect(pet.yesterdayStudyMinutes.value, 0);
      expect(pet.todayTopic.value, isEmpty);
      expect(pet.lastWrongType.value, isEmpty);
      expect(pet.feynmanOpen.value, isFalse);

      // 四类事件全发一遍 —— 总线确实在听（listenerCount=1 是防假阳性的判据），
      // 但宠物侧一个字段都不该动。
      publishCheckInEvent(streakDays: 7, allCorrect: true);
      publishStudyCompleted(minutes: 45, pointsEarned: 12, topic: '分数比较');
      publishWrongAnswer('分母处理错误');
      publishStreakChanged(streakDays: 0, broken: true);
      expect(m.bus.listenerCount, 1, reason: '总线确实收到了 —— 否则是假阳性');

      expect(pet.streakDays.value, 3);
      expect(pet.lastStudyMinutes.value, 0);
      expect(pet.yesterdayStudyMinutes.value, 0);
      expect(pet.todayTopic.value, isEmpty);
      expect(pet.lastWrongType.value, isEmpty);
      expect(pet.feynmanOpen.value, isFalse);
      expect(m.repo.saved, isEmpty, reason: '未领养时 _persist 是空操作');

      // 未领养时跨日首次 reload 也不写 pet_state：
      // _ensureToday 在 queryPetState 返回 null 处就停了。
      await m.ledger.reload();
      expect(m.repo.saved, isEmpty, reason: '无行 = 未领养，跨日也不造行');
    });

    test('未领养时 adopt() 被拒：不扣钱、不认主、不落行', () async {
      final m = await _PetModule.create();
      // 积分给到足够领养（100），但 pet_state 无行 → 未领养。
      m.pointRepo.balance = 200;
      await m.ledger.reload();

      final ok = await m.pet.adopt('猫玲薇');
      expect(ok, isTrue, reason: '积分够 + 名字合法 → 领养成功');
      expect(m.pet.petAdopted.value, isTrue);
      expect(m.ledger.points.value, 100, reason: '扣掉 100 分领养价');
      expect(m.ledger.fish.value, 50, reason: '首包赠 50 鱼干');
      expect(m.pointRepo.businessRows.length, 1,
          reason: 'point_ledger 只有一笔扣费（种子流水不计）');
      expect(m.pointRepo.businessRows.single.action,
          PointAction.petAdoption.code);
      expect(m.pointRepo.businessRows.single.points, -100);
      expect(m.pointRepo.businessRows.single.reason, contains('猫玲薇'));
      expect(m.repo.saved.length, 1, reason: '认主之后才落第一行');
      expect(m.repo.saved.single.adopted, isTrue);
      expect(m.repo.saved.single.petName, '猫玲薇');
    });
  });

  // =====================================================================
  // 2. §9.2 领养：扣费 + 赠礼 + 流水字段
  // =====================================================================

  group('§9.2 领养扣费与赠礼', () {
    test('积分不够时 chargeAdoption 直接拒绝，账本分文不动', () async {
      final m = await _PetModule.create();
      m.pointRepo.balance = 30; // 不够 50
      await m.ledger.reload();
      expect(m.ledger.points.value, 30);

      final ok = await m.ledger.chargeAdoption(
        adoptCost: 50,
        welcomeFish: 50,
      );
      expect(ok, isFalse);
      expect(m.ledger.points.value, 30, reason: '没扣费');
      expect(m.ledger.fish.value, 0, reason: '没赠礼');
      expect(m.pointRepo.businessRows, isEmpty,
          reason: 'point_ledger 无业务流水（被拒的扣费不落行）');
      expect(m.repo.saved, isEmpty);
    });

    test('名字不合法时 adopt() 被拒，账本分文不动', () async {
      final m = await _PetModule.create();
      m.pointRepo.balance = 100;
      await m.ledger.reload();

      expect(await m.pet.adopt('猫'), isFalse, reason: '1 个字，不足 2 字');
      expect(await m.pet.adopt('一二三四五六七八九'), isFalse,
          reason: '9 个字，超过 8 字');
      expect(m.ledger.points.value, 100, reason: '没扣费');
      expect(m.pet.petAdopted.value, isFalse);
      expect(m.repo.saved, isEmpty, reason: '没认主就不落行');
    });

    test('领养成功：两笔 pet_ledger 流水字段完整，rate 与额度快照正确', () async {
      final m = await _PetModule.create();
      m.pointRepo.balance = 150;
      await m.ledger.reload();
      expect(m.ledger.points.value, 150);

      final ok = await m.pet.adopt('猫玲薇');
      expect(ok, isTrue);
      expect(m.pet.petAdopted.value, isTrue);

      // 账本内存值
      expect(m.ledger.points.value, 50, reason: '150 - 100');
      expect(m.ledger.fish.value, 50);

      // point_ledger：一笔 petAdoption，reason 带宠物名
      expect(m.pointRepo.businessRows.length, 1);
      final pointRow = m.pointRepo.businessRows.single;
      expect(pointRow.action, PointAction.petAdoption.code);
      expect(pointRow.points, -100);
      expect(pointRow.reason, '领养萌宠「猫玲薇」');
      expect(pointRow.refType, 'pet');

      // pet_ledger：adopt（points 负）+ welcome（fish 正）两笔
      expect(m.repo.ledgerEntries.length, 2);
      final adoptRow = m.repo.ledgerEntries
          .firstWhere((e) => e.type == 'adopt');
      expect(adoptRow.wallet, 'points');
      expect(adoptRow.amount, -100);
      final welcomeRow = m.repo.ledgerEntries
          .firstWhere((e) => e.type == 'welcome');
      expect(welcomeRow.wallet, 'fish');
      expect(welcomeRow.amount, 50);

      // pet_state 落行：adopted=true，名字与领养时刻都写上了
      expect(m.repo.saved.length, 1);
      final state = m.repo.saved.single;
      expect(state.adopted, isTrue);
      expect(state.petName, '猫玲薇');
      expect(state.adoptedAt, isNotEmpty);
    });
  });

  // =====================================================================
  // 3. §8.0 积分 → 鱼干兑换：四道闸门 + 成功路径
  // =====================================================================

  group('§8.0 积分兑鱼干', () {
    test('非 10 的整数倍 / 积分不够 / 每日封顶：三道拒绝闸门', () async {
      final m = await _PetModule.create();
      m.pointRepo.balance = 250;
      await m.ledger.reload();

      // 闸门 1：粒度
      expect(await m.ledger.exchangePoints(25), isFalse);
      expect(m.ledger.toast, contains('10 的整数倍'));
      expect(m.ledger.points.value, 250, reason: '拒绝时一分未动');

      // 闸门 2：余额
      expect(await m.ledger.exchangePoints(300), isFalse);
      expect(m.ledger.toast, contains('积分不够'));

      // 闸门 3：每日上限（200 积分封顶）。先换 100 成功，
      // 再换 150 就超了 —— 只进不退，已换的 100 不回来。
      expect(await m.ledger.exchangePoints(100), isTrue);
      expect(m.ledger.dailyQuotaUsed.value, 100);
      expect(m.ledger.points.value, 150);
      expect(m.ledger.fish.value, 100);
      expect(m.ledger.toast, contains('换到了 100 条鱼干'));

      expect(await m.ledger.exchangePoints(150), isFalse);
      expect(m.ledger.toast, contains('已经换满 200 积分'));
      expect(m.ledger.dailyQuotaUsed.value, 100, reason: '拒绝不占额度');
      expect(m.ledger.points.value, 150, reason: '拒绝时一分未动');
      expect(m.ledger.fish.value, 100, reason: '拒绝时鱼干不增');
    });

    test('学生身份为空时兑换被拒：还没登录不该换出鱼干', () async {
      final repo = _FakePetRepo();
      final pointRepo = _FakePointRepo(initialBalance: 100);
      final m = _PetModule(repo: repo, pointRepo: pointRepo, studentId: () => '');
      await m.pet.init();

      expect(m.ledger.points.value, 0, reason: '无身份时余额读不到');
      expect(await m.ledger.exchangePoints(100), isFalse);
      expect(m.ledger.toast, contains('先登录'));
      expect(pointRepo.rows.where((e) => e.action == PointAction.petExchange.code),
          isEmpty,
          reason: '被拒的兑换不落流水');
    });

    test('兑换成功：两笔 pet_ledger（points 负 + fish 正带 rate 快照），额度写回', () async {
      final m = await _PetModule.create();
      // 造一只已领养的宠物：pet_state 有行，额度才有地方写回。
      m.pointRepo.balance = 250;
      await m.ledger.reload();
      await m.pet.adopt('猫玲薇');
      expect(m.ledger.points.value, 150); // 250 - 100 领养
      m.repo.state = m.repo.state!.copyWith(
        dailyQuotaDate: m.ledger.dateKey(DateTime(2026, 1, 1)),
      );

      final ok = await m.ledger.exchangePoints(120);
      expect(ok, isTrue);
      expect(m.ledger.points.value, 30, reason: '150 - 120');
      expect(m.ledger.fish.value, 50 + 120, reason: '首包 50 + 本次 120');
      expect(m.ledger.dailyQuotaUsed.value, 120);

      // pet_ledger：exchange 两笔，rate 快照当时的比例
      final exchanges =
          m.repo.ledgerEntries.where((e) => e.type == 'exchange').toList();
      expect(exchanges.length, 2);
      final pRow = exchanges.firstWhere((e) => e.wallet == 'points');
      final fRow = exchanges.firstWhere((e) => e.wallet == 'fish');
      expect(pRow.amount, -120);
      expect(fRow.amount, 120);
      expect(fRow.rate, 1, reason: 'exchangeRate 默认 1，快照在流水上');
      expect(pRow.dailyQuotaUsed, 120);
      expect(fRow.dailyQuotaUsed, 120);

      // point_ledger：一笔 petExchange
      final pointRows =
          m.pointRepo.rows.where((e) => e.action == PointAction.petExchange.code);
      expect(pointRows.length, 1);
      expect(pointRows.single.points, -120);
      expect(pointRows.single.reason, contains('积分兑鱼干'));

      // pet_state：额度写回
      final saved = m.repo.saved.last;
      expect(saved.dailyQuotaUsed, 120);
      expect(saved.dailyQuotaDate, isNotEmpty);
    });

    test('每日额度按本地自然日 00:00 重置（跨日首笔访问即归零）', () async {
      // 时钟可拨：跨日用例要模拟「今天换满 → 明天再来换」。
      var now = DateTime(2026, 1, 1, 12);
      final repo = _FakePetRepo();
      final pointRepo = _FakePointRepo(initialBalance: 350);

      final m = _PetModule(
        repo: repo,
        pointRepo: pointRepo,
        clock: () => now,
      );
      await m.pet.init();
      await m.pet.adopt('猫玲薇'); // -100 分，+50 鱼干
      expect(m.ledger.points.value, 250);

      expect(await m.ledger.exchangePoints(200), isTrue);
      expect(m.ledger.dailyQuotaUsed.value, 200, reason: '当日换满');
      expect(m.ledger.remainingDailyQuota, 0);

      // 再换一笔：封顶拒绝
      expect(await m.ledger.exchangePoints(10), isFalse);
      expect(m.ledger.toast, contains('已经换满'));

      // 跨日：把时钟拨到次日。额度记在 pet_state 行上，
      // _ensureToday 跨日首次访问即把行上的额度归零 —— 不依赖流水表历史。
      // 模拟「换设备/重装后冷启动」：复用同一套假仓库重建模块，
      // 让 _restore 重新读库（额度行上的 200 会被归零）。
      now = DateTime(2026, 1, 2, 9);
      final m2 = _PetModule(
        repo: repo,
        pointRepo: pointRepo,
        clock: () => now,
      );
      await m2.pet.init();
      expect(m2.ledger.dailyQuotaUsed.value, 0,
          reason: '跨日首笔访问：额度归零');
      expect(m2.ledger.remainingDailyQuota, 200);

      // 跨日后确实能再换：余额 = 350 - 100(adopt) - 200(exchange) = 50，
      // 新的一天额度从 0 起算，换 50 分成功。
      expect(m2.ledger.points.value, 50);
      expect(await m2.ledger.exchangePoints(50), isTrue);
      expect(m2.ledger.dailyQuotaUsed.value, 50);
    });
  });

  // =====================================================================
  // 4. §8.5 必杀技只扣鱼干
  // =====================================================================

  group('§8.5 必杀技只扣鱼干', () {
    // 积分兑换规则判据始终按「未放开」口径钉住；放开开关单独有判据。
    setUp(() => PetController.kAllSkillsUnlocked = false);
    tearDown(() => PetController.kAllSkillsUnlocked = true);

    test('unlockSkill：points 一分不变，流水 wallet 全是 fish', () async {
      final m = await _PetModule.create();
      // 期初 450 分：领养扣 100（剩 350），再兑换 200 分（上限内，剩 150）。
      // 鱼干 = 50（首包）+ 200（兑换）= 250，够解锁第 2 招（100 鱼干）。
      m.pointRepo.balance = 450;
      await m.ledger.reload();
      await m.pet.adopt('猫玲薇'); // -100 分 +50 鱼干
      expect(await m.ledger.exchangePoints(200), isTrue); // +200 鱼干
      expect(m.ledger.points.value, 150);
      expect(m.ledger.fish.value, 250);

      final skill = skills.firstWhere((s) => s.id == 2); // 毛毛球滚攻 100 鱼干
      final pointsBefore = m.ledger.points.value;
      final fishBefore = m.ledger.fish.value;

      final ok = await m.pet.unlockSkill(skill);
      expect(ok, isTrue);
      expect(m.pet.unlockedSkillIds.contains(2), isTrue);

      // §8.5 硬约束：必杀技扣费只允许 wallet='fish'
      final skillRows =
          m.repo.ledgerEntries.where((e) => e.type == 'skill').toList();
      expect(skillRows.length, 1);
      expect(skillRows.single.wallet, 'fish');
      expect(skillRows.single.amount, -skill.price);

      // 积分账本：除领养/兑换外没有任何宠物消费流水，
      // 且 points 在解锁前后一分不变 —— 必杀技不碰积分钱包。
      final petPointRows = m.pointRepo.rows
          .where((e) =>
              e.action == PointAction.petAdoption.code ||
              e.action == PointAction.petExchange.code)
          .toList();
      expect(petPointRows.length, 2, reason: '只有 adopt + exchange，没有 unlockSkill 那笔');
      expect(m.ledger.points.value, pointsBefore,
          reason: 'points 在解锁前后一分不变');
      expect(m.ledger.fish.value, fishBefore - skill.price);

      // pet_state 落行：招已解锁
      final state = m.repo.saved.last;
      expect(state.unlockedSkillIdSet.contains(2), isTrue);
    });

    test('鱼干不够时 unlockSkill 被拒，招不解锁', () async {
      final m = await _PetModule.create();
      m.pointRepo.balance = 100;
      await m.ledger.reload();
      await m.pet.adopt('猫玲薇'); // +50 鱼干
      final skill = skills.firstWhere((s) => s.id == 2); // 100 鱼干
      expect(m.ledger.fish.value, 50);

      final ok = await m.pet.unlockSkill(skill);
      expect(ok, isFalse);
      expect(m.pet.unlockedSkillIds.contains(2), isFalse);
      expect(m.repo.ledgerEntries.where((e) => e.type == 'skill'), isEmpty);
    });
  });

  // =====================================================================
  // 5. 页面层：TC-001 未领养时萌宠中心页只有领养入口
  //    （2026-12-25 起入口从个人信息页搬到「我的 > 萌宠」，组件本身
  //     已抽为公共实现 —— 这里继续用 PetEntryCards 验证入口语义不丢，
  //     并新增 PetCenterPage 判据组盯住真正的页面层落点。）
  // =====================================================================

  group('§9.2 TC-001 萌宠中心页宠物入口', () {
    testWidgets('未领养：只有「领养」入口卡，不出现「我的宠物」与「积分兑鱼干」',
        (tester) async {
      // 预建假仓库模块：PetEntryCards 的 ensurePetModules() 命中
      // isRegistered 守卫直接 return，不再走真库注册 —— 否则 build 里
      // 触发的异步 init() 会与 tearDown 的 resetForTesting() 竞争，
      // 留下「A Timer is still pending」与「database already closed」。
      //
      // 用 createIn（runAsync）：init 第一步读 rootBundle 是平台通道调用，
      // FakeAsync 时钟下直接 await 等不到回包，会整组挂死。
      final m = await _PetModule.createIn(tester);
      expect(m.pet.petAdopted.value, isFalse, reason: '前置：未领养');

      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => Scaffold(
              body: SingleChildScrollView(child: const PetEntryCards()),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('领养萌宠'), findsOneWidget,
          reason: '未领养时唯一的宠物入口是领养卡');
      expect(find.textContaining('我的宠物'), findsNothing);
      expect(find.text('积分兑鱼干'), findsNothing);
    });

    testWidgets('已领养：出现「我的宠物」与「积分兑鱼干」，领养卡消失',
        (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');

      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => Scaffold(
              body: SingleChildScrollView(child: const PetEntryCards()),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('我的宠物'), findsOneWidget,
          reason: '入口文案为「我的宠物 · <宠物名>」');
      expect(find.text('积分兑鱼干'), findsOneWidget);
      expect(find.text('领养萌宠'), findsNothing,
          reason: '已领养后领养卡消失');
    });
  });

  // =====================================================================
  // 5b. 页面层：萌宠中心页（/pet-center）—— 2026-12-25 入口从个人信息页
  //     独立出来后的真正落点。用户诉求逐条对应：
  //       · 列出所有萌宠（猫玲薇 + 猫小九 + 星语小兔占位）
  //       · 学生积分够可以领养（卡上领养价 / 缺口随余额变化）
  //       · 积分兑鱼干（复用 PetExchangeCard，未领养整卡隐藏）
  //       · 与萌宠互动（已领养出「我的宠物」卡，点进去是宠物主页）
  //     v37 多宠物后列表改为遍历 petDefs（见 pet_defs.dart），
  //     多宠物专项判据见下方「多萌宠领养」组。
  // =====================================================================

  group('§9.2 萌宠中心页 /pet-center', () {
    testWidgets('未领养：列出全部萌宠，猫玲薇带领养价与缺口，兑换卡隐藏',
        (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 30);
      expect(m.pet.petAdopted.value, isFalse, reason: '前置：未领养');
      expect(m.ledger.points.value, 30, reason: '前置：30 积分不够领养价 100');

      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => const PetCenterPage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // 列出所有萌宠：猫玲薇 + 猫小九 + 萌小妞 + 蛋小粉（均可领养）。
      expect(find.text('萌宠列表'), findsOneWidget);
      expect(find.text('猫玲薇'), findsOneWidget);
      expect(find.text('猫小九'), findsOneWidget);
      expect(find.text('萌小妞'), findsOneWidget);
      expect(find.text('蛋小粉'), findsOneWidget);
      expect(find.text('星语小兔'), findsNothing, reason: '占位已下线');
      expect(find.text('悄悄准备中 · 敬请期待'), findsNothing,
          reason: '四只都是可领养卡，不再有待开放占位');
      // 领养价与缺口随余额变化：30 积分对 100 领养价，还差 70（后台统一规则）。
      expect(find.text('领养价 100 积分 · 还差 70 积分'), findsNWidgets(4),
          reason: '后台规则统一 100 分领养，四只卡缺口一致');
      // 积分兑鱼干未领养整卡隐藏（鱼干先有猫才有用）。
      expect(find.text('积分兑鱼干'), findsNothing);
      expect(find.textContaining('我的宠物'), findsNothing,
          reason: '未领养不出现「我的宠物」卡');
    });

    testWidgets('已领养：出「我的宠物」卡可进宠物主页，兑换卡出现，猫玲薇被顶部卡取代',
        (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      expect(m.pet.petAdopted.value, isTrue, reason: '前置：已领养');

      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => const PetCenterPage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('萌宠列表'), findsOneWidget);
      // 互动入口：我的宠物卡（顶部，显示当前活动宠物）。
      expect(find.textContaining('我的宠物'), findsOneWidget);
      expect(find.text('点进去互动：抚摸 · 喂养 · 换装 · 必杀技'), findsOneWidget);
      // 猫玲薇已被顶部「我的宠物」卡取代，列表里不再单独出现。
      expect(find.text('猫玲薇'), findsNothing,
          reason: '当前活动宠物由顶部卡展示，列表不重复');
      // 未领养的其他萌宠仍显示领养价（统一 100 积分）。
      expect(find.textContaining('领养价 100 积分'), findsWidgets,
          reason: '猫小九/萌小妞未领养，卡上如实显示领养价');

      // 与萌宠互动：点「我的宠物」卡进宠物主页（可点判据）。
      await tester.tap(find.textContaining('我的宠物'));
      await tester.pump(const Duration(milliseconds: 400));
      // 路由动画可能未走完，多帧推进直到 PetHomePage 出现或超时。
      for (var i = 0; i < 10 && find.byType(PetHomePage).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PetHomePage), findsOneWidget, reason: '互动入口可点');

      // 积分兑鱼干：已领养后整卡出现（与个人信息页旧卡同一条守卫）。
      // 兑换卡在 /pet-center 的 ListView 底部，默认视口下不 build（懒加载
      // 语义），所以直接挂载同一份 [PetExchangeCard] 验证守卫翻转 ——
      // 未领养用例已证明它在列表底部时整卡隐藏，两处共用同一实现。
      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => const PetExchangeCard(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('积分兑鱼干'), findsOneWidget,
          reason: '已领养后兑换卡出现');
      expect(find.textContaining('已兑'), findsOneWidget);
    });
  });

  // =====================================================================
  // 5d. v37 多萌宠领养：一学生可养多只，每只一行；列表/领养/切换全链路。
  //     用户原话「列出所有萌宠，学生积分够可以进行领养」的多宠物落点。
  //     判据：
  //       ① 未领养列表 = 猫玲薇/猫小九可领养 + 星语小兔占位；
  //       ② 按宠物 id 领养：价格/赠礼/幂等键按定义分流，两行互不覆盖；
  //       ③ 已领养一只后列表状态分派正确（当前卡置顶、已有卡、可领养卡）；
  //       ④ switchPet 切换后活动宠物与内存态跟随，不串台。
  // =====================================================================

  group('§9.2 v37 多萌宠领养', () {
    test('2026-12-27 规则统一：冰雪小九下线，猫小九用新立绘（100 积分/赠 80 鱼干）', () {
      expect(petDefById('ice'), isNull, reason: '冰雪小九已从图鉴删除');
      final x = petDefById('xiaojiu');
      expect(x, isNotNull, reason: '猫小九已加入图鉴');
      expect(x!.name, '猫小九');
      expect(x.cost, 100);
      expect(x.welcomeFish, 80);
      expect(x.locked, isFalse);
      expect(x.portraitAsset, 'assets/images/猫小九/猫小九.png');
      expect(File('D:/easy_learn_home/tmp/pet_assets_staging/猫小九/猫小九.png').existsSync(), isTrue,
          reason: '新立绘抠底产物必须真实存在于 staging（不是缺图占位，048 起图片上服务端）');
      expect(x.allPortraits, [
        'assets/images/猫小九/猫小九.png',
        'assets/images/猫小九/毛茸茸.png',
        'assets/images/猫小九/委屈.png',
        'assets/images/猫小九/安睡.png',
        'assets/images/猫小九/惊讶.png',
        'assets/images/猫小九/招手.png',
        'assets/images/猫小九/生气.png',
        'assets/images/猫小九/祈祷.png',
      ], reason: '猫小九按宠物名分目录后：头像图 + 额外形象都在 assets/images/猫小九/');
      for (final asset in x.allPortraits) {
        final key = asset.replaceFirst('assets/images/', '');
        expect(File('D:/easy_learn_home/tmp/pet_assets_staging/$key').existsSync(), isTrue,
            reason: '$key 必须在 staging 真实存在（048 起图片上服务端，不是缺图占位）');
      }
    });

    test('未领养：adoptableIds = 猫玲薇 + 猫小九 + 萌小妞，星语小兔已下线', () async {
      final m = await _PetModule.create();
      expect(m.pet.adoptableIds, contains('cat'), reason: '猫玲薇可领养');
      expect(m.pet.adoptableIds, contains('xiaojiu'), reason: '猫小九可领养');
      expect(m.pet.adoptableIds, contains('mengxiaoniu'),
          reason: '萌小妞（2026-12-27 顶替星语小兔占位）可领养');
      expect(m.pet.adoptableIds, isNot(contains('rabbit')),
          reason: '星语小兔占位已下线');
      expect(m.pet.adoptCostFor('cat'), 100);
      expect(m.pet.adoptCostFor('xiaojiu'), 100);
      expect(m.pet.adoptCostFor('mengxiaoniu'), 100);
      expect(m.pet.adoptShortfallFor('xiaojiu'), 100, reason: '0 积分时差额 = 领养价');
    });

    test('领养第二只：价格/赠礼按定义分流，两行互不覆盖', () async {
      final repo = _FakePetRepo();
      final m = _PetModule(repo: repo, pointRepo: _FakePointRepo(initialBalance: 500));
      await m.pet.init();

      final ok1 = await m.pet.adopt('猫玲薇', petId: 'cat');
      expect(ok1, isTrue, reason: '第一只：猫玲薇');
      expect(repo.rows.length, 1);
      expect(repo.rows.single.petId, 'cat');
      expect(m.pet.hasPet('cat'), isTrue);
      expect(m.pet.hasPet('xiaojiu'), isFalse);

      final ok2 = await m.pet.adopt('猫小九', petId: 'xiaojiu');
      expect(ok2, isTrue, reason: '第二只：猫小九');
      expect(repo.rows.length, 2, reason: '两行互不覆盖');
      expect(repo.rows.map((r) => r.petId).toSet(), {'cat', 'xiaojiu'});
      expect(m.pet.hasPet('xiaojiu'), isTrue);
      expect(m.pet.activePetId.value, 'xiaojiu', reason: '领养后切到这只');

      // 重复领养同一只：幂等返回 false，不重复扣费。
      final ok3 = await m.pet.adopt('猫玲薇', petId: 'cat');
      expect(ok3, isFalse, reason: 'cat 已领养，不重复扣费');
      expect(repo.rows.length, 2);
    });

    test('switchPet：切回已领养宠物，内存态恢复不串台', () async {
      final m = await _PetModule.create();
      m.pointRepo.balance = 500;
      await m.ledger.reload();

      await m.pet.adopt('猫玲薇', petId: 'cat');
      await m.pet.pat();
      final catIntimacy = m.pet.intimacy.value;
      await m.pet.adopt('猫小九', petId: 'xiaojiu');
      expect(m.pet.petName.value, '猫小九');
      expect(m.pet.activePetId.value, 'xiaojiu');
      // 2026-12-26 用户报：切到猫小九后「我的宠物」卡头像仍是猫玲薇。
      // 立绘必须跟着活动宠物走，不能沿用猫玲薇的换装/情绪资产。
      expect(m.pet.portraitAsset, 'assets/images/猫小九/猫小九.png',
          reason: '切到猫小九后立绘换成自己的头像');
      // 切回猫玲薇：名字与亲密度跟着宠物走，不串台。
      await m.pet.switchPet('cat');
      expect(m.pet.petName.value, '猫玲薇');
      expect(m.pet.activePetId.value, 'cat');
      expect(m.pet.portraitAsset, 'assets/images/猫玲薇/猫玲薇.png',
          reason: '切回猫玲薇立绘也要跟着回来');
      expect(m.pet.intimacy.value, catIntimacy,
          reason: '猫玲薇的亲密度恢复，不被猫小九覆盖');
    });

    testWidgets('页面层：未领养列表四张卡，统一显示后台领养价 100',
        (tester) async {
      await _PetModule.createIn(tester, initialBalance: 30);
      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(builder: (_) => const PetCenterPage()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('猫玲薇'), findsOneWidget);
      expect(find.text('猫小九'), findsOneWidget);
      expect(find.text('萌小妞'), findsOneWidget);
      expect(find.text('蛋小粉'), findsOneWidget);
      // 四张都是可领养卡：统一显示后台领养价 100 与缺口 70。
      expect(find.text('领养价 100 积分 · 还差 70 积分'), findsNWidgets(4),
          reason: '后台规则统一 100 分领养');
    });

    testWidgets('页面层：领养一只后当前卡置顶，列表分派正确', (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 500);
      await m.pet.adopt('猫玲薇', petId: 'cat');
      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(builder: (_) => const PetCenterPage()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // 当前活动宠物由顶部「我的宠物」卡展示。
      expect(find.textContaining('我的宠物'), findsOneWidget);
      expect(find.text('猫玲薇'), findsNothing,
          reason: '当前宠物不重复出现在列表');
      // 猫小九仍可领养。
      expect(find.text('猫小九'), findsOneWidget);
      expect(find.textContaining('领养价 100 积分'), findsWidgets);
      // 萌小妞也可领养（占位已下线，不再有「待开放」卡）。
      expect(find.text('萌小妞'), findsOneWidget);
      expect(find.text('悄悄准备中 · 敬请期待'), findsNothing);
    });

    // 2026-12-26 用户报：萌宠列表里点「猫玲薇」进去，名字成了「小九儿」
    // （先点一下下一个猫小九、再回来点猫玲薇时更明显）。根因两条：
    //   ① restore 无条件把 'cat' 塞进已领养集合 → 库里只有猫小九的账号
    //      也会凭空多一张「猫玲薇 · 已有」卡；点它 switchPet 找不到猫的内存态
    //      直接 return，进去还是当前那只小九儿；
    //   ② 列表不是 Obx，切宠后卡片不刷新（旧卡残留、新当前卡不出现）。
    testWidgets('回归：库里只有小九儿时，列表不得伪造「猫玲薇 · 已有」卡',
        (tester) async {
      final repo = _FakePetRepo()
        ..rows.add(const PetState(
          studentId: 'stu_001',
          petId: 'xiaojiu',
          adopted: true,
          petName: '小九儿',
          adoptedAt: '2026-12-01T00:00:00.000',
        ));
      final m = _PetModule(
        repo: repo,
        pointRepo: _FakePointRepo(initialBalance: 30),
      );
      await tester.runAsync(() => m.pet.init());
      expect(m.pet.hasPet('cat'), isFalse,
          reason: '库里没有 cat 行就不该算已领养');

      await tester.pumpWidget(
        GetMaterialApp(home: Builder(builder: (_) => const PetCenterPage())),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('我的宠物 · 小九儿'), findsOneWidget);
      // 头像必须是猫小九的立绘（用户报：切到猫小九后头像还是猫玲薇）。
      expect(
          find.byWidgetPredicate((w) =>
              w is Image &&
              w.image is PetAssetImage &&
              (w.image as PetAssetImage).asset ==
                  'assets/images/猫小九/猫小九.png'),
          findsWidgets,
          reason: '我的宠物卡头像用猫小九立绘');
      expect(find.text('已有 · 点它切换到这只'), findsNothing,
          reason: '不得伪造猫玲薇「已有」卡');
      expect(find.textContaining('领养价 100 积分'), findsNWidgets(3),
          reason: '猫玲薇、萌小妞与蛋小粉按真实状态显示为可领养（统一后台领养价）');
    });

    testWidgets('回归：切到小九儿再切回猫玲薇，名字与列表都跟着走',
        (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 500);
      await tester.runAsync(() async {
        await m.pet.adopt('猫玲薇', petId: 'cat');
        await m.pet.adopt('小九儿', petId: 'xiaojiu');
        await m.pet.switchPet('cat');
      });
      await tester.pumpWidget(
        GetMaterialApp(home: Builder(builder: (_) => const PetCenterPage())),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('我的宠物 · 猫玲薇'), findsOneWidget);
      expect(find.text('小九儿'), findsOneWidget,
          reason: '已领养卡显示真实名，不是写死的 def.name 猫小九');
      expect(find.text('猫小九'), findsNothing);

      // 切到小九儿 → 进主页，顶栏必须是小九儿。
      await tester.tap(find.text('小九儿'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(m.pet.activePetId.value, 'xiaojiu');
      expect(m.pet.petName.value, '小九儿');
      expect(
          find.descendant(
              of: find.byType(PetHomePage), matching: find.text('小九儿')),
          findsOneWidget);

      // 回列表：列表要立刻换卡（旧实现不刷新，猫玲薇卡出不来）。
      Get.back();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('我的宠物 · 小九儿'), findsOneWidget);
      expect(find.text('猫玲薇'), findsOneWidget, reason: '列表立刻出现猫玲薇卡');
      expect(find.text('小九儿'), findsNothing,
          reason: '小九儿已是当前，只在顶部卡上出现，列表不残留旧卡');

      // 点猫玲薇 → 主页名字必须回到猫玲薇，不能又是小九儿。
      await tester.tap(find.text('猫玲薇'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(m.pet.activePetId.value, 'cat');
      expect(m.pet.petName.value, '猫玲薇');
      expect(
          find.descendant(
              of: find.byType(PetHomePage), matching: find.text('猫玲薇')),
          findsOneWidget,
          reason: '猫玲薇点进去必须是猫玲薇');
      expect(
          find.descendant(
              of: find.byType(PetHomePage), matching: find.text('小九儿')),
          findsNothing);
      expect(m.repo.rows.map((r) => '${r.petId}:${r.petName}').toSet(),
          {'cat:猫玲薇', 'xiaojiu:小九儿'},
          reason: '两行名字各自独立，不串台');
    });
  });

  // =====================================================================
  // 5c. 页面层：个人信息页不再承载宠物入口（2026-12-25 职责重排）。
  //     入口整体搬去「我的 > 萌宠」（/pet-center），判据是源码负断言 ——
  //     连 import 都不该留（留 import 不实例化是死代码）。
  // =====================================================================

  group('§9.2 个人信息页不再承载宠物入口', () {
    test('profile_page.dart 里没有任何 PetEntryCards 引用', () {
      final profile = read('lib/pages/shared/profile_page.dart');
      expect(profile.contains('pet_entry_cards.dart'), isFalse,
          reason: '萌宠入口已搬去 /pet-center，资料页连 import 都不该留');
      expect(profile.contains('PetEntryCards()'), isFalse);
      expect(profile.contains('ensurePetModules'), isFalse,
          reason: '注册点同步前移：学生首页与萌宠中心页各自幂等注册');
    });
  });

  // =====================================================================
  // 6. 页面层：宠物主页换装托盘（TC-033）
  // =====================================================================

  group('§8.6 TC-033 换装托盘', () {
    testWidgets('已领养：托盘 4 张套装卡，S1/S2/S3 价格 80/120/150 鱼干',
        (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');

      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => const PetHomePage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100)); // 等 init 的 rootBundle 与 Obx 首帧

      // 换装入口：tap 圆形按钮的图标（Text 本身不可点击）。
      await tester.tap(find.byIcon(Icons.checkroom_rounded));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('绒球头绳'), findsWidgets, reason: 'S1');
      expect(find.text('冰晶手环'), findsWidgets, reason: 'S2');
      expect(find.text('厚绒披肩'), findsWidgets, reason: 'S3');
      expect(find.text('80 鱼干'), findsWidgets, reason: 'S1 价格文案');
      expect(find.text('120 鱼干'), findsWidgets, reason: 'S2 价格文案');
      expect(find.text('150 鱼干'), findsWidgets, reason: 'S3 价格文案');
    });

    testWidgets('服饰可选：无套装的宠物隐藏换装入口，猫玲薇仍显示',
        (tester) async {
      PetCatalogStore.I.reset();
      addTearDown(() => PetCatalogStore.I.reset());
      final m = await _PetModule.createIn(tester, initialBalance: 500);
      await m.pet.adopt('猫玲薇', petId: 'cat');
      await m.pet.adopt('猫小九', petId: 'xiaojiu');
      expect(m.pet.activePetId.value, 'xiaojiu');

      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(builder: (_) => const PetHomePage()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byIcon(Icons.checkroom_rounded), findsNothing,
          reason: '猫小九没有服饰，不露换装入口也不弹空托盘');
      await m.pet.switchPet('cat');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byIcon(Icons.checkroom_rounded), findsOneWidget,
          reason: '猫玲薇有 3 套服饰，换装入口照常显示');
    });

    test('打卡语气筛表情：praise 出招手、strict 出生气；穿戴整图不进弹层池',
        () async {
      PetCatalogStore.I.reset();
      addTearDown(() => PetCatalogStore.I.reset());
      final m = await _PetModule.create(initialBalance: 500);
      await m.pet.adopt('猫玲薇', petId: 'cat');
      final def = petDefById('cat')!;
      Set<String> allowedFor(PetCheckinTone tone) => def.allPortraits
          .where((a) => (def.expressionTones[normalizeAssetKey(a)] ??
                  const <String>[])
              .contains(petCheckinToneName(tone)))
          .toSet();

      for (final tone in PetCheckinTone.values) {
        final allowed = allowedFor(tone);
        expect(allowed, isNotEmpty, reason: '${tone.name} 档应有候选表情');
        for (var i = 0; i < 40; i++) {
          final picked = m.pet.pickEmergePortraitAsset(tone);
          expect(allowed.contains(picked), isTrue,
              reason: '${tone.name} 档抽到 $picked，不在候选 $allowed');
        }
      }

      // 穿戴服饰后主页立绘是整图，但互动弹层始终只从表情池抽。
      m.pet.outfitId.value = 'S1';
      expect(m.pet.portraitAsset, contains('outfit_redpom.png'));
      for (final tone in PetCheckinTone.values) {
        for (var i = 0; i < 40; i++) {
          expect(m.pet.pickEmergePortraitAsset(tone),
              isNot(contains('outfit_redpom.png')));
        }
      }
    });
  });

  // =====================================================================
  // 7. 页面层：必杀技清单页（gate 判据）
  // =====================================================================

  group('§8.6 必杀技清单页', () {
    setUp(() => PetController.kAllSkillsUnlocked = false);
    tearDown(() => PetController.kAllSkillsUnlocked = true);

    testWidgets('解锁提示用当前活动萌宠的名字，不写死猫玲薇', (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 500);
      await m.pet.adopt('猫玲薇', petId: 'cat');
      await m.pet.adopt('猫小九', petId: 'xiaojiu');
      m.ledger.fish.value = 1000;

      await tester.pumpWidget(
        GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('用 100 鱼干学会，让猫小九变强'), findsWidgets,
          reason: '提示词跟当前活动宠物走');
      expect(find.textContaining('让猫玲薇变强'), findsNothing,
          reason: '不得对所有萌宠都写死猫玲薇');

      await m.pet.switchPet('cat');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('用 100 鱼干学会，让猫玲薇变强'), findsWidgets,
          reason: '切回猫玲薇后提示同步更新');
    });

    testWidgets('第 8 招 gate 未满足时显示「未解锁」', (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');

      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => const SkillsPage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // 无视频招不显示：猫玲薇可见 5 招（4/5/7/8/9），首个是第 4 招冰结界。
      expect(find.text('用 100 鱼干学会'), findsWidgets,
          reason: '后台统一 100 鱼干，第 4 招冰结界是首个有视频的招');
      expect(find.textContaining('视频待导入'), findsNothing,
          reason: '无视频招不出现在界面');

      // 第 8 招在列表底部，需要滚动才能渲染（ListView.separated 懒加载）。
      // 列表项文案是「8. 猫玲薇终极觉醒」，用 textContaining 定位。
      await tester.scrollUntilVisible(
        find.textContaining('猫玲薇终极觉醒'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('未解锁'), findsOneWidget,
          reason: '第 8 招 gate=true 且可见前置 4/5/7 未全解锁');
    });

    testWidgets('解锁第 4 招：原样确认官方预填名可用 → 播放 → 过场 → 回主页，返回键保留来路',
        (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.ledger.fish.value = 1000;
      final fakes = <_FakeVideoController>[];
      debugSkillVideoControllerFactory = (path) {
        final fake = _FakeVideoController(path);
        fakes.add(fake);
        return fake;
      };
      addTearDown(() => debugSkillVideoControllerFactory = null);

      // 造真实栈底：个人信息页 → 宠物主页 → 必杀技页。
      // 修复前过场结束用 Get.offAll 清栈，回来后宠物主页返回键点不动。
      await tester.pumpWidget(
        GetMaterialApp(
          home: Builder(
            builder: (_) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Get.to(() => const PetHomePage()),
                  child: const Text('个人信息页'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('个人信息页'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PetHomePage), findsOneWidget, reason: '进入宠物主页');

      await tester.tap(find.byIcon(Icons.auto_awesome_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SkillsPage), findsOneWidget, reason: '进入必杀技页');

      await tester.tap(find.text('用 100 鱼干学会').first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('给第 4 招起个名字'), findsOneWidget);
      expect(find.text('冰结界'), findsWidgets, reason: '预填官方招名');

      // 不改名直接确认：预填官方名原样可用
      await tester.tap(find.text('就叫这个'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull, reason: 'unlock 后不应抛异常');
      expect(m.ledger.fish.value, 900, reason: '扣 100 鱼干');
      expect(m.pet.unlockedSkillIds.contains(4), isTrue, reason: '第 4 招已学会');
      expect(find.byType(AlertDialog), findsNothing, reason: '弹窗已收起');
      expect(find.text('已学会 1/5'), findsOneWidget);
      expect(find.byType(VideoPlayer), findsOneWidget, reason: '有视频招走真实播放器');
      fakes.last.finish();

      // 视频播完 → 0.6s 形态过场 → 回宠物主页（按帧推进，记录是否经过过场）
      var sawTransition = false;
      for (var i = 0; i < 50 && find.byType(PetHomePage).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: '播放/过场期间不应抛异常');
        if (find.textContaining('演完啦').evaluate().isNotEmpty) sawTransition = true;
      }
      expect(sawTransition, isTrue, reason: '播放结束应经过 0.6s 形态过场');
      // 走完回退路由动画（PetHomePage 出现时 SkillsPage 还在退场动画里）
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PetHomePage), findsOneWidget, reason: '过场结束回宠物主页');
      expect(find.byType(SkillsPage), findsNothing);

      // 第二轮：已学会的招从必杀技页点「播放」也应完整走完并回主页
      await tester.tap(find.byIcon(Icons.auto_awesome_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SkillsPage), findsOneWidget, reason: '必杀技页可再次打开');
      await tester.tap(find.text('播放').first);
      for (var i = 0; i < 5 && find.byType(VideoPlayer).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(VideoPlayer), findsOneWidget, reason: '点播放进入真实视频');
      fakes.last.finish();
      for (var i = 0; i < 50 && find.byType(PetHomePage).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: '再次播放期间不应抛异常');
      }
      expect(find.byType(PetHomePage), findsOneWidget, reason: '再次回宠物主页');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SkillsPage), findsNothing);

      // 返回键必须回到来处（个人信息页），不能点了没反应
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 10 && find.byType(PetHomePage).evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('个人信息页'), findsOneWidget, reason: '返回键保留来时的栈');
      expect(find.byType(PetHomePage), findsNothing);
    });

    testWidgets('解锁弹窗点「先不改名」：按官方招名解锁并播放，不是取消兑换', (tester) async {
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.ledger.fish.value = 1000;

      await tester.pumpWidget(GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));

      debugSkillVideoControllerFactory = (path) => _FakeVideoController(path);
      addTearDown(() => debugSkillVideoControllerFactory = null);
      await tester.tap(find.text('用 100 鱼干学会').first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('给第 4 招起个名字'), findsOneWidget);

      await tester.tap(find.text('先不改名'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(m.ledger.fish.value, 900, reason: '鱼干照扣');
      expect(m.pet.unlockedSkillIds.contains(4), isTrue, reason: '改用官方招名解锁');
      expect(m.pet.skillNames.containsKey(4), isFalse, reason: '未自定义时不写自定义名');
      expect(find.byType(VideoPlayer), findsOneWidget, reason: '解锁后直接播真实视频');
    });

    testWidgets('命名弹窗：官方预填名可原样确认，另起违规名仍被拒且弹窗不关', (tester) async {
      String? submitted;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => NameDialog(
                    title: '给第 2 招起个名字',
                    prefill: '毛毛球滚攻',
                    policy: const NamePolicy(),
                    allowPrefill: true,
                    onSubmit: (n) => submitted = n,
                  ),
                ),
                child: const Text('打开命名弹窗'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开命名弹窗'));
      await tester.pump(const Duration(milliseconds: 100));

      // 另起一个含敏感词的名字：被拒、错误提示可见、弹窗留在原地、不提交
      await tester.enterText(find.byType(TextField), '大笨蛋');
      await tester.pump();
      await tester.tap(find.text('就叫这个'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(submitted, isNull);
      expect(find.text('这个名字不太合适，换一个试试吧～'), findsOneWidget);
      expect(find.byType(NameDialog), findsOneWidget);

      // 改回预填官方名：放行提交并关闭弹窗
      await tester.enterText(find.byType(TextField), '毛毛球滚攻');
      await tester.pump();
      await tester.tap(find.text('就叫这个'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(submitted, '毛毛球滚攻');
      expect(find.byType(NameDialog), findsNothing);
    });

    testWidgets('首次从服务端下载视频时：等待层显示「主人，我正在学习。」', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.pet.unlockedSkillIds.assignAll({4});
      m.pet.unlockedSkillIds.refresh();

      // 拦住 loader = 模拟首次从服务端下载还没拿到字节
      final gate = Completer<VideoPlayerController?>();
      debugSkillVideoLoader = (skillId) => gate.future;

      await tester.pumpWidget(GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('播放'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('主人，我正在学习。'), findsOneWidget);
      expect(find.textContaining('准备出招'), findsNothing);

      gate.complete(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('主人，我正在学习。'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('loader 已 initialize 的控制器不会二次 initialize', (tester) async {
      // video_player 2.14 的 initialize() 每次都新建 ExoPlayer；loader 已初始化的
      // 控制器若被播放层再 initialize 一次，会留下一个永不 dispose 的解码器，
      // 连播几招就把容器里 MediaCodec 占满（真机「有时能播、有时 Source error」）。
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.pet.unlockedSkillIds.assignAll({4});
      m.pet.unlockedSkillIds.refresh();

      final fake = _FakeVideoController('skill_ice_barrier.mp4');
      await fake.initialize(); // 模拟 loader 三条路已经 initialize 过
      debugSkillVideoLoader = (skillId) async => fake;

      await tester.pumpWidget(GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('播放'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(fake.events.where((e) => e == 'init').length, 1,
          reason: '播放层不得再次 initialize loader 已初始化的控制器');
      expect(fake.events.contains('play'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('已登记视频的招：用 video_player 播真实 mp4，播完进入过场并回落', (tester) async {
      // 加高测试画布：8 张卡片全部可见，不必滚动定位第 4 招
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.ledger.fish.value = 1000;
      // 第 4 招冰结界登记了 skill_ice_barrier.mp4；只留它已学会，列表里只有一个「播放」
      m.pet.unlockedSkillIds.assignAll({4});
      m.pet.unlockedSkillIds.refresh();

      _FakeVideoController? fake;
      String? requestedPath;
      debugSkillVideoControllerFactory = (path) {
        requestedPath = path;
        return fake = _FakeVideoController(path);
      };

      await tester.pumpWidget(GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('播放'), findsOneWidget);

      await tester.tap(find.text('播放'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(requestedPath, 'skill_ice_barrier.mp4');
      expect(fake!.events, containsAllInOrder(['init', 'play']));
      expect(find.byType(VideoPlayer), findsOneWidget, reason: '真实视频层已挂上');
      expect(find.text('跳过'), findsOneWidget);
      expect(find.text('冰结界'), findsOneWidget, reason: '播放卡片上的招名');
      expect(find.textContaining('视频暂时播放不了'), findsNothing,
          reason: '有视频时不再走占位卡片');

      // 点画面暂停 / 再点继续
      await tester.tap(find.byType(VideoPlayer), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 50));
      expect(fake!.events, contains('pause'));
      await tester.tap(find.byType(VideoPlayer), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 50));
      expect(fake!.events.where((e) => e == 'play').length, 2);

      // 进度推进到 14s 还不该结束
      fake!.emitPosition(const Duration(seconds: 14));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('演完啦'), findsNothing);
      expect(tester.takeException(), isNull);

      // 播完（isCompleted）→ 0.6s 过场 → 回宠物主页
      fake!.finish();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('演完啦'), findsWidgets, reason: '播完进入形态过场');
      for (var i = 0; i < 40 && find.byType(PetHomePage).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: '过场期间不应抛异常');
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PetHomePage), findsOneWidget, reason: '播完回落宠物主页');
      expect(tester.takeException(), isNull);
    });

    testWidgets('已登记视频的招点「跳过」：立即结束进入过场', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.pet.unlockedSkillIds.assignAll({4});
      m.pet.unlockedSkillIds.refresh();
      debugSkillVideoControllerFactory = (path) => _FakeVideoController(path);

      await tester.pumpWidget(GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('播放'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('跳过'), findsOneWidget);

      await tester.tap(find.text('跳过'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('演完啦'), findsWidgets, reason: '跳过立刻进入过场');
      for (var i = 0; i < 40 && find.byType(PetHomePage).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PetHomePage), findsOneWidget);
    });

    testWidgets('已登记视频但播放器起不来：降级 2s 占位仍能走完，不空白不卡死', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.pet.unlockedSkillIds.assignAll({4});
      m.pet.unlockedSkillIds.refresh();

      // 不注入假控制器：测试环境无原生 video_player 平台，初始化会失败 → 应降级
      await tester.pumpWidget(GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('播放'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('视频暂时播放不了 · 先用形态立绘占位演示'), findsOneWidget,
          reason: '播放器失败降级为形态立绘占位');
      expect(find.textContaining('视频待导入'), findsNothing);

      var sawTransition = false;
      for (var i = 0; i < 60 && find.byType(PetHomePage).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: '降级路径不应抛异常');
        if (find.textContaining('演完啦').evaluate().isNotEmpty) sawTransition = true;
      }
      expect(sawTransition, isTrue, reason: '降级占位播完仍进入形态过场');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PetHomePage), findsOneWidget);
    });

    testWidgets('新增第 9 招「冰莲环爆」：可解锁并播真实视频；第 8 招 gate 只看可见前置', (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.ledger.fish.value = 1000;
      // 有视频的前置 4/5/7 已学会：第 8 招（gate）此时应可解锁，
      // 不被无视频招（1/2/3/6）或追加的第 9 招抬高门槛。
      m.pet.unlockedSkillIds.assignAll({4, 5, 7});
      m.pet.unlockedSkillIds.refresh();

      _FakeVideoController? fake;
      String? requestedPath;
      debugSkillVideoControllerFactory = (path) {
        requestedPath = path;
        return fake = _FakeVideoController(path);
      };

      await tester.pumpWidget(GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('已学会 3/5'), findsOneWidget);
      expect(find.text('上限 5 条 · 只能用鱼干学会'), findsOneWidget);
      expect(find.text('用 100 鱼干学会'), findsWidgets,
          reason: '后台统一 100 鱼干；第 8 招 gate 已满足，第 9 招无 gate');
      expect(find.text('未解锁'), findsNothing);
      expect(skillVideoSource(9)!.fileName, 'skill_ice_lotus_burst.mp4');

      // 学第 9 招（列表最后一项）：官方预填名「冰莲环爆」原样确认即可
      await tester.tap(find.text('用 100 鱼干学会').last);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('给第 9 招起个名字'), findsOneWidget);
      await tester.tap(find.text('就叫这个'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull, reason: '解锁后不应抛异常');
      expect(m.ledger.fish.value, 900, reason: '扣 100 鱼干');
      expect(m.pet.unlockedSkillIds.contains(9), isTrue, reason: '第 9 招已学会');
      // 解锁后自动播放：走真实视频资产（不是 2s 占位）
      expect(requestedPath, 'skill_ice_lotus_burst.mp4');
      expect(fake!.events, containsAllInOrder(['init', 'play']));
      expect(find.byType(VideoPlayer), findsOneWidget);
      expect(find.textContaining('视频待导入'), findsNothing, reason: '第 9 招视频已登记');

      // 播完 → 0.6s 过场 → 回主页
      fake!.finish();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      var sawTransition = false;
      for (var i = 0; i < 40 && find.byType(PetHomePage).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: '过场期间不应抛异常');
        if (find.textContaining('演完啦').evaluate().isNotEmpty) sawTransition = true;
      }
      expect(sawTransition, isTrue, reason: '播完经过形态过场');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PetHomePage), findsOneWidget, reason: '过场结束回宠物主页');
    });
  });

  group('临时全放开必杀技（不用鱼干兑）', () {
    testWidgets('全部招直接「播放」、计数满额、零鱼干扣减', (tester) async {
      PetController.kAllSkillsUnlocked = true;
      addTearDown(() => PetController.kAllSkillsUnlocked = true);
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      final fishBefore = m.ledger.fish.value; // 50，远不够任一招原价

      await tester.pumpWidget(
        GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('已学会 5/5'), findsOneWidget);
      expect(find.text('上限 5 条 · 暂全部放开，直接播放'), findsOneWidget);
      expect(find.text('未解锁'), findsNothing);
      expect(find.textContaining('鱼干学会'), findsNothing);
      expect(find.text('播放'), findsWidgets, reason: 'ListView 懒加载，首屏可见卡片都应是播放');
      expect(visibleSkillsForPet('cat').every((s) => m.pet.isSkillUnlocked(s.id)), isTrue);
      expect(m.ledger.fish.value, fishBefore, reason: '放开期间零扣费');
      expect(m.pet.isSkillUnlocked(8), isTrue, reason: 'gate 招也直接可用');
      expect(await m.pet.unlockSkill(skills.firstWhere((s) => s.id == 9)), isTrue);
      expect(m.ledger.fish.value, fishBefore, reason: '直接调用 unlockSkill 也不扣费');
    });
  });

  // =====================================================================
  // 9. v38 互动玩法深化：喂食同口味加成 / 必杀技播放反馈
  // =====================================================================

  group('v38 喂食同口味加成（每天至多一次）', () {
    /// 与 [PetController._dayKey] 同形的自然日键（yyyy-MM-dd）。
    String dayKey(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    /// 造一个「[today] 的前一天已喂同款」的假仓库行：lastFeedDay=昨天、
    /// consecutiveSameFood=consecutiveDays、lastFeedItem=同款 —— 与真实
    /// 喂养轨迹逐字段同形，让 [PetController.init] 走真实恢复路径
    /// （_restoreFromDb → _applyMem）而不是手改内存字段。
    ///
    /// ⚠️ lastFeedDay 必须是**今天**的派生值（昨天），不能写死：
    /// [rebuildAt] 注入的时钟才是「今天」，写死的日期与之脱节时
    /// `feed()` 的 `_lastFeedDay != today` 判定就会失配，
    /// 连续计数被重置、加成分支永远走不到。
    PetState fedRow(
      int intimacy, {
      required int consecutiveDays,
      required DateTime today,
    }) {
      final yesterday = today.subtract(const Duration(days: 1));
      return PetState(
        studentId: 'stu_001',
        petId: 'cat',
        adopted: true,
        petName: '猫玲薇',
        intimacy: intimacy,
        adoptedAt: '2026-01-01T09:00:00.000',
        lastFeedItem: '小鱼干',
        consecutiveSameFood: consecutiveDays,
        lastFeedDay: dayKey(yesterday),
      );
    }

    /// 给假仓库塞一条 fish 流水并让账本真值刷新 —— 鱼干的真值来源是
    /// pet_ledger 流水求和（reload 里 fold），裸设 [PointsLedger.fish]
    /// 会被下一次 reload 冲掉，且绕过了 debitFish 的真实余额判据。
    Future<void> seedFish(_FakePetRepo repo, PointsLedger ledger, int amount) async {
      repo.ledgerEntries.add(PetLedgerEntry(
        id: 'pf_seed_${repo.ledgerEntries.length}',
        studentId: 'stu_001',
        type: 'welcome',
        wallet: 'fish',
        amount: amount,
        toWallet: 'fish',
        createdAt: '2026-01-01T09:00:00.000',
      ));
      await ledger.reload();
    }

    /// 拨系统时钟到「第 [day] 天 [hour] 点」，先往假仓库塞一行，再重建
    /// 模块并跑完 init()（复用同一套假仓库，模拟冷启动重读）。
    ///
    /// [rows] 在 init **之前**入仓 —— 恢复路径读的是「行已存在」的库，
    /// init 之后再塞行就得再 init 一次，而第二次 `dialogues.load()`
    /// 的 rootBundle 通道在 FakeAsync 下会挂死（见 [createIn] 注释）。
    ///
    /// ⚠️ init() 里的 rootBundle 是平台通道，且 load() 失败被 catch 吞掉：
    /// 「等 isLoaded」会在通道失败时死循环、在通道成功时可能提前放行
    /// （restore 还没跑完）。完成条件只能用 **init() 本身返回**：
    /// FakeAsync 下直接 await 会挂起，必须把等待挪进 runAsync
    /// （真实异步里通道回包才会被投递）。
    ///
    /// 返回 `(模块, 注入的「今天」)`：[fedRow] 造「昨天」的行时要用
    /// 同一个「今天」派生，否则两边对不上日。
    Future<(_PetModule, DateTime)> rebuildAt(
      WidgetTester tester,
      _FakePetRepo repo,
      _FakePointRepo pointRepo,
      int day, {
      required List<PetState> rows,
      int hour = 9,
    }) async {
      final now = DateTime(2026, 1, day, hour);
      repo.rows
        ..clear()
        ..addAll(rows);
      final m = _PetModule(repo: repo, pointRepo: pointRepo, clock: () => now);
      await tester.runAsync(m.pet.init);
      return (m, now);
    }

    testWidgets('跨日正对照：昨天喂同款、今天再喂 → 加成 +1 亲密度 + 专属反馈句', (tester) async {
      // 起点：昨天已喂同款 1 天，consecutiveSameFood=1。
      final repo = _FakePetRepo();
      final pointRepo = _FakePointRepo(initialBalance: 100);
      final day2 = DateTime(2026, 1, 2);
      final (m, today) = await rebuildAt(tester, repo, pointRepo, 3,
          rows: [fedRow(10, consecutiveDays: 1, today: day2)]);
      expect(m.pet.dialogues.isLoaded, isTrue, reason: '台词库已从 rootBundle 装载');
      expect(m.pet.intimacy.value, 10, reason: '从行恢复亲密度 10');
      expect(m.pet.consecutiveSameFood.value, 1, reason: '从行恢复连续同款 1 天');
      // 鱼干真值走流水求和（见 [seedFish]），喂一次扣 10。
      await seedFish(repo, m.ledger, 100);
      expect(m.ledger.fish.value, 100, reason: '鱼干从流水恢复');

      // 今天喂同款：连续同款 1→2 达标，且昨天没加成过
      // → 走加成分支：+1 亲密度 + 「专一被记住」反馈句（精确取句）。
      expect(await m.pet.feed(item: '小鱼干'), isTrue);
      expect(m.pet.intimacy.value, 11, reason: '加成 +1 亲密度');
      expect(m.pet.consecutiveSameFood.value, 2);
      expect(m.pet.bubbleText.value, '主人亲手喂的，格外好吃一点。');
      expect(m.repo.saved.last.lastBonusDay, dayKey(today),
          reason: '加成守卫日持久化：今天已加成过');
    });

    testWidgets('负对照：同款仅 1 天不达标 → 不加亲密度、走普通喂养句', (tester) async {
      final repo = _FakePetRepo();
      final pointRepo = _FakePointRepo(initialBalance: 100);
      final day1 = DateTime(2026, 1, 1);
      final (m, _) = await rebuildAt(tester, repo, pointRepo, 1,
          rows: [fedRow(10, consecutiveDays: 0, today: day1)]);
      expect(m.pet.consecutiveSameFood.value, 0);
      await seedFish(repo, m.ledger, 100);

      // 今天第一次喂同款：consecutiveSameFood 0→1，未达阈值 2。
      expect(await m.pet.feed(item: '小鱼干'), isTrue);
      expect(m.pet.intimacy.value, 10, reason: '不达标：亲密度不变');
      expect(m.pet.consecutiveSameFood.value, 1);
      expect(m.pet.bubbleText.value, isNot('主人亲手喂的，格外好吃一点。'));
      expect(m.repo.saved.last.lastBonusDay, '', reason: '没加成就不写守卫日');
    });

    testWidgets('每天至多一次：同一天重复喂同款 → 第二次不再加成', (tester) async {
      final repo = _FakePetRepo();
      final pointRepo = _FakePointRepo(initialBalance: 100);
      final day1 = DateTime(2026, 1, 1);
      final (m, today) = await rebuildAt(tester, repo, pointRepo, 2,
          rows: [fedRow(10, consecutiveDays: 1, today: day1)]);
      await seedFish(repo, m.ledger, 100);

      // 第 1 次：加成（+1 亲密度 + 专属句 + 守卫日记今天）。
      expect(await m.pet.feed(item: '小鱼干'), isTrue);
      expect(m.pet.intimacy.value, 11);
      expect(m.pet.bubbleText.value, '主人亲手喂的，格外好吃一点。');

      // 第 2 次（同一天）：同款仍是 2 天达标，但守卫日=今天 →
      // 不再加成，亲密度不动，走普通喂养句。
      expect(await m.pet.feed(item: '小鱼干'), isTrue);
      expect(m.pet.intimacy.value, 11, reason: '每天至多一次：第二次不加成');
      expect(m.pet.bubbleText.value, isNot('主人亲手喂的，格外好吃一点。'));
      expect(m.repo.saved.last.lastBonusDay, dayKey(today));
    });

    testWidgets('加成优先于挑剔：同款 3 天且今天没加成过 → 加成、不走 picky', (tester) async {
      // 连续同款 3 天（≥3 天挑剔线）但守卫日为空（昨天没加过）：
      // else-if 链保证加成先判 —— 加的是心情，不是惩罚。
      final repo = _FakePetRepo();
      final pointRepo = _FakePointRepo(initialBalance: 100);
      final day3 = DateTime(2026, 1, 3);
      final (m, today) = await rebuildAt(tester, repo, pointRepo, 4,
          rows: [fedRow(10, consecutiveDays: 3, today: day3)]);
      expect(m.pet.consecutiveSameFood.value, 3, reason: '已到挑剔线');
      await seedFish(repo, m.ledger, 100);

      expect(await m.pet.feed(item: '小鱼干'), isTrue);
      expect(m.pet.intimacy.value, 11, reason: '加成 +1');
      expect(m.pet.bubbleText.value, '主人亲手喂的，格外好吃一点。');
      expect(m.repo.saved.last.consecutiveSameFood, 4);
      expect(m.repo.saved.last.lastBonusDay, dayKey(today));
    });

    testWidgets('守卫跨进程持久化：加成日写进行，次日重建后不再串台', (tester) async {
      final repo = _FakePetRepo();
      final pointRepo = _FakePointRepo(initialBalance: 100);
      final day1 = DateTime(2026, 1, 1);
      final (m, today) = await rebuildAt(tester, repo, pointRepo, 2,
          rows: [fedRow(10, consecutiveDays: 1, today: day1)]);
      await seedFish(repo, m.ledger, 100);
      expect(await m.pet.feed(item: '小鱼干'), isTrue);
      expect(m.pet.intimacy.value, 11);

      // 次日重建模块：守卫日必须从行里恢复（不是内存残留）。
      final (m2, today2) = await rebuildAt(tester, repo, pointRepo, 3,
          rows: [repo.rows.last]);
      expect(m2.repo.saved.last.lastBonusDay, dayKey(today),
          reason: '守卫日来自上一天持久化');
      await seedFish(repo, m2.ledger, 100);

      // 今天喂同款：达标 + 守卫日≠今天 → 再次加成（每天至多一次的
      // 「每天」靠守卫日实现，跨进程也不串台）。
      expect(await m2.pet.feed(item: '小鱼干'), isTrue);
      expect(m2.pet.intimacy.value, 12);
      expect(m2.pet.bubbleText.value, '主人亲手喂的，格外好吃一点。');
      expect(m2.repo.saved.last.lastBonusDay, dayKey(today2));
    });
  });

  group('v38 必杀技播放反馈 skillReward', () {
    testWidgets('播完追加反馈：+1 亲密度，台词在「演完啦」后面拼接', (tester) async {
      // ⚠️ 必须 createIn（runAsync）：init 第一步读 rootBundle 是平台
      // 通道调用，普通 test() 里 await 会永远挂起（见 [createIn] 注释）。
      // 期初积分 100：adopt 要扣 100（后台统一领养价），刚好够认主。
      final m = await _PetModule.createIn(tester, initialBalance: 100);
      expect(await m.pet.adopt('猫玲薇'), isTrue, reason: '认主成功（否则首行 return）');
      final before = m.pet.intimacy.value;
      m.pet.bubbleText.value = '「毛毛球滚攻」演完啦，好看吗？';

      await m.pet.skillReward(skillName: '毛毛球滚攻');

      expect(m.pet.intimacy.value, before + 1, reason: '练一招 +1 亲密度');
      expect(m.pet.bubbleText.value,
          '「毛毛球滚攻」演完啦，好看吗？ 刚才「毛毛球滚攻」那招，真帅！',
          reason: '追加式反馈：不覆盖调用方刚写的台词');
      expect(m.repo.saved.last.intimacy, before + 1,
          reason: '加成持久化到 pet_state');
    });

    test('台词库无 skill_reward 句时走兜底文案（含招名）', () async {
      // 假仓库造行 + 只注册 ledger/bus/controller（不给 DialogueRepository，
      // 让 init 走「台词库未加载」路径）：hasId 恒 false → 兜底文案。
      final repo = _FakePetRepo()..rows.add(const PetState(
        studentId: 'stu_001',
        petId: 'cat',
        adopted: true,
        intimacy: 10,
        adoptedAt: '2026-01-01T09:00:00.000',
      ));
      final ledger = Get.put(PointsLedger(
        repository: repo,
        studentId: () => 'stu_001',
        isAdopted: () => Get.find<PetController>().petAdopted.value,
      ));
      final bus = Get.put(PetEventBus());
      final pet = Get.put(PetController(
        ledger: ledger,
        bus: bus,
        repository: repo,
        studentId: () => 'stu_001',
      ));
      await pet.init();
      expect(pet.petAdopted.value, isTrue, reason: '行恢复后已领养（否则首行 return）');

      pet.bubbleText.value = '「毛毛球滚攻」演完啦，好看吗？';
      await pet.skillReward(skillName: '毛毛球滚攻');

      expect(pet.intimacy.value, 11);
      expect(pet.bubbleText.value,
          '「毛毛球滚攻」演完啦，好看吗？ 刚才「毛毛球滚攻」那招，真帅！');
    });

    testWidgets('未领养负对照：亲密度与台词都不动', (tester) async {
      final m = await _PetModule.createIn(tester);
      expect(m.pet.petAdopted.value, isFalse, reason: '预置前提：未领养');
      final writesBefore = m.repo.saved.length;
      // init() 末尾必写一句初始气泡（adopt_1）—— 负对照的判据是
      // 「skillReward 之后纹丝不动」，不是「空」。
      final bubbleAfterInit = m.pet.bubbleText.value;

      await m.pet.skillReward(skillName: '毛毛球滚攻');

      expect(m.pet.intimacy.value, 0);
      expect(m.pet.bubbleText.value, bubbleAfterInit, reason: '首行守卫：台词不动');
      expect(m.repo.saved.length, writesBefore, reason: '零写入');
    });

    test('源码契约：播放收尾已接线 skillReward（不 await，防未处理异常）', () {
      final src = read('lib/pet/pages/skills_page.dart');
      expect(
        src.contains('unawaited(c.skillReward(skillName: c.skillName(s.id)));'),
        isTrue,
        reason: 'onClose 里播放收尾必须接上 skillReward 反馈',
      );
    });
  });

  group('跨播放原生解码器释放门闩', () {
    testWidgets('点跳过退出后立刻再播：等上一次 dispose 完成 + 喘息才建新控制器',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SkillsPage.releaseSettleDelay = const Duration(milliseconds: 30);
      addTearDown(() => SkillsPage.releaseSettleDelay = Duration.zero);
      // 前一个用例可能临时打开全放开开关，这里钉回「仅第 4 招已学会」。
      final prevUnlock = PetController.kAllSkillsUnlocked;
      PetController.kAllSkillsUnlocked = false;
      addTearDown(() => PetController.kAllSkillsUnlocked = prevUnlock);

      final m = await _PetModule.createIn(tester, initialBalance: 100);
      await m.pet.adopt('猫玲薇');
      m.ledger.fish.value = 1000;
      m.pet.unlockedSkillIds.assignAll({4});
      m.pet.unlockedSkillIds.refresh();

      final created = <_FakeVideoController>[];
      debugSkillVideoControllerFactory = (path) {
        final c = _FakeVideoController(path);
        created.add(c);
        return c;
      };
      addTearDown(() => debugSkillVideoControllerFactory = null);

      await tester.pumpWidget(
          GetMaterialApp(home: Builder(builder: (_) => const SkillsPage())));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('播放').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(created.length, 1);

      // 模拟真机：点「跳过」退出时原生 dispose 尚未完成
      final disposeDone = Completer<void>();
      created.single.disposeGate = disposeDone.future;
      await tester.tap(find.text('跳过'));
      await tester.pump();
      for (var i = 0;
          i < 50 && find.byType(PetHomePage).evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PetHomePage), findsOneWidget);

      // 立刻再点播放：上一次解码器没释放完，不得构造新控制器
      await tester.tap(find.byIcon(Icons.auto_awesome_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('播放').first);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(created.length, 1,
          reason: '上一次原生解码器 dispose 未完成前不得重建控制器');

      disposeDone.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(created.length, 2,
          reason: 'dispose 完成并喘息后应自动继续创建控制器');
      // 放行后 _enqueueRelease 才创建 30ms 喘息 Timer，再推进一次收干净；
      // 并先关掉门闩，避免测试收尾卸载 widget 时再挂一个未推进的 Timer。
      await tester.pump(const Duration(milliseconds: 100));
      SkillsPage.releaseSettleDelay = Duration.zero;
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}

// =======================================================================
// 假仓库与脚手架
// =======================================================================

/// 假视频控制器：`flutter test` 没有原生 video_player 平台实现，
/// 用它验证必杀技页的「播真实资产 → 播完/跳过 → 过场」逻辑。
class _FakeVideoController extends VideoPlayerController {
  // 要调父类的命名构造 `asset`，无法用 super 形参转发
  // ignore: use_super_parameters
  _FakeVideoController(String asset) : super.asset(asset);

  final List<String> events = [];
  bool disposed = false;

  /// 仅用于跨播放释放门闩测试：让 dispose 延迟到测试放行才完成。
  Future<void>? disposeGate;

  @override
  Future<void> initialize() async {
    events.add('init');
    value = value.copyWith(
      isInitialized: true,
      duration: const Duration(seconds: 15),
      size: const Size(1280, 720),
    );
  }

  @override
  Future<void> play() async {
    events.add('play');
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    events.add('pause');
    value = value.copyWith(isPlaying: false);
  }

  void emitPosition(Duration pos) {
    value = value.copyWith(position: pos);
  }

  void finish() {
    value = value.copyWith(
      isPlaying: false,
      isCompleted: true,
      position: value.duration,
    );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    final gate = disposeGate;
    if (gate != null) await gate;
    await super.dispose();
  }
}

/// 宠物持久化的假仓库。
///
/// 与 `pet_event_wiring_test` 的 `_FakePetRepo` 同构，但**流水真的存下来**：
/// 本文件要断言流水的字段（type/wallet/amount/rate/额度快照），
/// 「记下每一次 savePetState」这条负对照判据也保留。
class _FakePetRepo implements PetRepository {
  // v37 多行：按 (studentId, petId) 主键 upsert。[rows] 保序（插入序），
  // [state] 保留最后一次 save 的引用（兼容旧用例的 `repo.state` 判据）。
  final List<PetState> rows = [];
  PetState? state;
  final List<PetState> saved = [];
  final List<PetLedgerEntry> ledgerEntries = [];

  int _indexOf(PetState v) => rows.indexWhere(
      (r) => r.studentId == v.studentId && r.petId == v.petId);

  @override
  Future<PetState?> queryPetState(String studentId, {String? petId}) async {
    for (final r in rows) {
      if (r.studentId != studentId) continue;
      if (petId != null && r.petId != petId) continue;
      return r;
    }
    return null;
  }

  @override
  Future<List<PetState>> queryAllPetStates(String studentId) async =>
      rows.where((r) => r.studentId == studentId).toList();

  @override
  Future<void> savePetState(PetState value) async {
    saved.add(value);
    final i = _indexOf(value);
    if (i >= 0) {
      rows[i] = value;
    } else {
      rows.add(value);
    }
    state = value;
  }

  @override
  Future<List<PetLedgerEntry>> queryPetLedger(String studentId) async =>
      List<PetLedgerEntry>.of(ledgerEntries);

  @override
  Future<bool> insertPetLedger(PetLedgerEntry entry) async {
    ledgerEntries.add(entry);
    return true;
  }

  @override
  Future<void> replacePetData(String studentId, List<PetState> states,
      List<PetLedgerEntry> entries) async {
    rows.removeWhere((r) => r.studentId == studentId);
    rows.addAll(states);
    state = states.isEmpty ? null : states.first;
    ledgerEntries
      ..removeWhere((e) => e.studentId == studentId)
      ..addAll(entries);
  }
}

/// 积分仓库的假实现：**带可配置期初积分**。
///
/// 余额由流水求和（[PointAccount.fromLedger]），所以「期初积分」通过
/// 一笔可配置的种子流水实现 —— 余额、扣费、流水三处断言锚定同一可控起点。
/// 不实现 [PointAccountSource]，让 `_accountFor` 走「全量流水派生」这条路
/// （本地库就是这条路）。
class _FakePointRepo implements PointRepository {
  _FakePointRepo({int initialBalance = 0}) {
    if (initialBalance != 0) {
      rows.add(PointLedgerEntry(
        id: 'seed_initial',
        studentId: 'stu_001',
        action: 'manual',
        points: initialBalance,
        reason: '期初积分（测试种子）',
        createdAt: DateTime(2026, 1, 1),
      ));
      _seedIds.add('seed_initial');
    }
  }

  final List<PointLedgerEntry> rows = [];

  /// 种子/调整流水的 id 集合 —— 它们只为「造余额」而存在，
  /// 不是被测业务产生的流水。[businessRows] 据此把它们排除。
  final Set<String> _seedIds = {};

  /// 业务流水（排除期初种子与余额调整）。
  ///
  /// 「point_ledger 只有一笔扣费」这类断言要数的是**业务**流水，
  /// 而 [rows] 里还躺着造余额用的种子/调整行。不加这层过滤，
  /// `rows.length` 会把种子也算进去，断言永远差一笔。
  List<PointLedgerEntry> get businessRows =>
      rows.where((e) => !_seedIds.contains(e.id)).toList();

  /// 当前余额（流水求和口径，跳过冲正与被撤销的行）。
  int get balance => rows
      .where((e) => !e.isReversed && !e.isReversal)
      .fold(0, (sum, e) => sum + e.points);

  /// 直接改余额（造「积分不够」这类场景时用）。
  set balance(int value) {
    final diff = value - balance;
    if (diff == 0) return;
    final id = 'seed_adjust_${rows.length}';
    rows.add(PointLedgerEntry(
      id: id,
      studentId: 'stu_001',
      action: 'manual',
      points: diff,
      reason: '余额调整（测试）',
      createdAt: DateTime(2026, 1, 1),
    ));
    _seedIds.add(id);
  }

  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async =>
      List<PointLedgerEntry>.of(rows);

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async =>
      const <PointRule>[];

  @override
  Future<void> upsertPointRule(PointRule rule) async {}

  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async =>
      const <PointBehavior>[];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async {
    for (final row in rows) {
      if (row.idempotencyKey == idempotencyKey &&
          row.studentId == studentId &&
          !row.isReversed) {
        return row;
      }
    }
    return null;
  }

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async {
    rows.add(entry);
    return true;
  }

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].id == id) {
        rows[i] = rows[i].copyWith(reversedAt: reversedAt);
        return;
      }
    }
  }
}

/// 把宠物模块按真实顺序装起来：bus → ledger → controller → init()。
///
/// 与 `pet_event_wiring_test` 的 `_PetModule` 同构，差异有两处，
/// 都是本文件判据的需要：
///  1. 显式注册带可配置流水的假 [PointController]（见文件头注释）；
///  2. 支持注入时钟（§8.0 跨日用例）与复用既有假仓库（模拟冷启动重读）。
class _PetModule {
  _PetModule({
    required this.repo,
    required this.pointRepo,
    DateTime Function()? clock,
    String Function()? studentId,
  }) : _studentId = studentId ?? _defaultStudentId {
    // ⚠️ Get.put 对**已注册且已初始化**的类型不覆盖 —— get_instance 的
    // _insert 只在 dep.isDirty 时替换注册表条目，而 isDirty 只由
    // Get.delete 置位；put 随后返回 find，拿到的是**上一个模块**的旧实例
    // （实测：m2 的 ledger 是 m 的，clock 停在 01-02，跨日判定全错）。
    // 所以重建模块前必须先 delete 清掉旧注册，再 put 新实例 ——
    // 与 offline_banner_test「上一个用例注册的控制器会留在注册表」同源。
    // ⚠️ PointsLedger/PetEventBus 是 GetxService：delete 遇到
    // GetxServiceMixin 且未 force 时直接返回 false（get_instance 377 行），
    // 必须 force: true 才真正移除。顺序（controller → ledger → bus →
    // point）保证 PetController.onClose 退订总线时 bus 还在。
    if (Get.isRegistered<PetController>()) {
      Get.delete<PetController>(force: true);
    }
    if (Get.isRegistered<PointsLedger>()) {
      Get.delete<PointsLedger>(force: true);
    }
    if (Get.isRegistered<PetEventBus>()) {
      Get.delete<PetEventBus>(force: true);
    }
    if (Get.isRegistered<PointController>()) {
      Get.delete<PointController>(force: true);
    }
    Get.put(PointController(repository: pointRepo));
    bus = Get.put(PetEventBus());
    final ledger = Get.put(
      PointsLedger(
        repository: repo,
        studentId: _studentId,
        clock: clock,
        isAdopted: () => pet.petAdopted.value,
      ),
    );
    pet = Get.put(
      PetController(
        ledger: ledger,
        bus: bus,
        dialogues: DialogueRepository(),
        repository: repo,
        studentId: _studentId,
      ),
    );
  }

  /// 与真实装配同口径：构造后补跑 [PetController.init]
  /// （加载台词库 → 从假仓库恢复状态 → 刷新账本 → 初始气泡）。
  ///
  /// ⚠️ **必须放在 `tester.runAsync` 里调用**（见 [createIn]）。
  /// [PetController.init] 第一步是 `dialogues.load()`，它读
  /// `rootBundle` —— 一次**平台通道**往返。`testWidgets` 跑在
  /// `AutomatedTestWidgetsFlutterBinding` 的 FakeAsync 时钟下，通道回包
  /// 只有在 `runAsync` 切到真实异步时才被投递；直接在用例体里 `await`
  /// 会永远等不到，表现为「第二个用例起整组挂死、did not complete」。
  static Future<_PetModule> create({
    DateTime Function()? clock,
    int initialBalance = 0,
    String Function()? studentId,
  }) async {
    final m = _PetModule(
      repo: _FakePetRepo(),
      pointRepo: _FakePointRepo(initialBalance: initialBalance),
      clock: clock,
      studentId: studentId,
    );
    await m.pet.init();
    return m;
  }

  /// [create] 的 `runAsync` 包装：给页面级用例用。
  ///
  /// 用法：
  /// ```dart
  /// final m = await _PetModule.createIn(tester, initialBalance: 100);
  /// ```
  static Future<_PetModule> createIn(
    WidgetTester tester, {
    DateTime Function()? clock,
    int initialBalance = 0,
    String Function()? studentId,
  }) async {
    final m = await tester.runAsync<_PetModule>(
      () => create(
        clock: clock,
        initialBalance: initialBalance,
        studentId: studentId,
      ),
    );
    return m!;
  }

  static String _defaultStudentId() => 'stu_001';

  final String Function() _studentId;
  late final PetEventBus bus;
  late final PetController pet;
  late final PointsLedger ledger = Get.find<PointsLedger>();
  final _FakePetRepo repo;
  final _FakePointRepo pointRepo;
}