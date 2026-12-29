import 'dart:io';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/checkin_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/controllers/review_controller.dart';
import 'package:easy_learn_app/controllers/student_controller.dart';
import 'package:easy_learn_app/models/checkin_models.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/review_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pet/data/dialogue_repository.dart';
import 'package:easy_learn_app/pet/domain/event_bus.dart';
import 'package:easy_learn_app/pet/domain/events.dart';
import 'package:easy_learn_app/pet/domain/pet_controller.dart';
import 'package:easy_learn_app/pet/domain/points_ledger.dart';
import 'package:easy_learn_app/pet/models/pet_ledger_entry.dart';
import 'package:easy_learn_app/pet/models/pet_state.dart';
import 'package:easy_learn_app/pet/publishers.dart';
import 'package:easy_learn_app/pet/repositories/pet_repository.dart';
import 'package:easy_learn_app/repositories/checkin_repository.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:easy_learn_app/services/checkin_question_parser.dart';
import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/database_service.dart';
import 'package:easy_learn_app/services/image_storage_service.dart';
import 'package:easy_learn_app/services/simulated_ai_data_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/db_test_helper.dart';
import 'helpers/fake_exporter.dart';

/// §9.1「事件接线」的验收判据：业务模块确实把事件发出来了，
/// 且**没领养时一切如常**。
///
/// 接线本身（`CheckinController._publishPetCheckin`、`ReviewController`
/// 的两处 `publish*`）读代码就能看见，但读代码看不见的恰恰是它坏掉时的样子：
///
///  * 发布点被挪到存档成功之前 → 弱网下卷没存上，宠物已经喊「打卡成功」；
///  * `Get.isRegistered` 守卫被删 → 没进过宠物页的孩子交卷直接抛 not found；
///  * [PetController.onReadOnlyEvent] 首行那道 `petAdopted` 守卫被删 →
///    未领养的孩子凭空多出一条气泡、`streakDays` 还被改写；
///
/// 三条都不会报错、都不会红屏，只会让「未领养 = 零影响」这句承诺悄悄失效。
/// 所以本文件**一半是正向判据、一半是负对照**，负对照不是凑数：
/// 它才是「未领养零影响」唯一的结构性证据。
///
/// ## 判据清单
///
///  1. 交卷成功 → 发出 [CheckIn]，`streakDays` 是「当天已完成份数」、
///     `allCorrect` 取**服务端存档那份**（与积分同一条约定）；
///  2. 存档失败（卷没存上）→ 一个事件都不发；
///  3. 复习结算写了答案 → 发出 [StudyCompleted]，带真实分钟数与本轮得分；
///  4. 全自评一轮（只标对错、没写答案）→ 不发 —— 和没做是一样的；
///  5. 判错回炉 / 错题落库 → 发出 [WrongAnswer]，带学生自己写的错因；
///  6. 全对毕业那一轮 → 不发 [WrongAnswer]；
///  7. `PetEventBus` 未注册 → 发布器静默返回，不抛、不改任何状态；
///  8. `petAdopted=false` 且控制器已注册 → 总线收到了，宠物侧一个字段都不动；
///  9. `petAdopted=true` → 同一批事件确实落进宠物状态（正对照，防「全绿是因为
///     事件根本没发出来」这种假阳性）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  Directory? tempDir;

  setUp(() async {
    tempDir = await setUpTestDatabase();
    Get.put(AuthController());
  });

  tearDown(() async {
    Get.reset();
    final dir = tempDir;
    tempDir = null;
    if (dir != null) await tearDownTestDatabase(dir);
  });

  /// 把 [events] 记在总线上 —— 订阅者自己的存在**不影响判据**：
  /// 本文件断言的是「业务发了什么」，不是「宠物听到之后做了什么」。
  ///
  /// 守卫判据是 `Get.isRegistered<PetEventBus>()`（不是 PetController），
  /// 所以「宠物模块有没有装起来」在 [GuardHarness] 里分开控制。
  List<PetReadOnlyEvent> record(PetEventBus bus) {
    final events = <PetReadOnlyEvent>[];
    bus.subscribe(events.add);
    return events;
  }

  group('打卡 → CheckIn', () {
    test('交卷成功就发一条 CheckIn，连续天数按「当天已完成份数」', () async {
      final h = _Harness();
      await h.submitWith(correct: 1);

      expect(h.events.length, 1, reason: '一份卷只发一条');
      final event = h.events.single;
      expect(event, isA<CheckIn>());
      expect((event as CheckIn).streakDays, 1);
      expect(event.allCorrect, isFalse, reason: '答对 1/2，不是全对');
    });

    test('全对（以服务端存档那份为准）→ allCorrect=true', () async {
      final h = _Harness();
      await h.submitWith(correct: 2);

      expect((h.events.single as CheckIn).allCorrect, isTrue);
    });

    test('CheckIn 带 wrongCount = 总题数 - 答对题数（宠物三档语气的真值）',
        () async {
      for (final correct in [2, 1, 0]) {
        final h = _Harness();
        final ok = await h.submitWith(correct: correct);
        expect(ok, isTrue);
        expect((h.events.single as CheckIn).wrongCount, 2 - correct,
            reason: '交 2 题对 $correct 题 ⇒ 错 ${2 - correct} 题');
      }
    });

    test(
      '本机判分与服务端不一致时，allCorrect 取服务端那份',
      () async {
        // 本机 2/2（学生看到的）、服务端存档 1/2。
        // 两边冲突时以服务端为准是整条链路既有约定，宠物反应不能另立一套。
        final h = _Harness();
        h.checkin.serverScoreOverride = 1;
        final ok = await h.submitWith(correct: 2);

        expect(ok, isTrue);
        expect(
          h.controller.doneRuns.single.result.value!.score,
          1,
          reason: '前置：服务端那份已覆盖本机判分',
        );
        expect(h.events.length, 1);
        expect((h.events.single as CheckIn).allCorrect, isFalse);
      },
    );

    test('同一天交两份：第二条的连续天数是 2', () async {
      final h = _Harness();
      await h.submitWith(correct: 1);
      // 第二份卷换个 id：同一天多份卷按 quiz id 去重计「当天已完成份数」。
      // 假仓库 generate 出来的 id 固定是 ck_test，交卷后手动换掉再重试存档。
      await h.submitWith(correct: 2);
      final second = h.controller.doneRuns.first;
      second.quiz.value = CheckinQuiz(
        id: 'ck_test_2',
        studentId: second.quiz.value.studentId,
        quizDate: second.quiz.value.quizDate,
        subject: second.quiz.value.subject,
        questions: second.quiz.value.questions,
        submittedResult: second.result.value,
      );
      await h.controller.retrySync(second);

      expect(h.events.length, 3);
      expect((h.events[1] as CheckIn).streakDays, 1);
      expect(
        (h.events.last as CheckIn).streakDays,
        2,
        reason: '口径是当天已完成份数，不是固定的 1',
      );
    });

    test('存档失败：卷没存上，宠物不该有「打卡成功」的反应', () async {
      final h = _Harness()..checkin.submitError = const DataApiException(
        code: 'network',
        message: '连不上数据服务',
      );
      final ok = await h.submitWith(correct: 2);

      expect(ok, isFalse, reason: '返回值说的是「是否已存到服务端」');
      expect(h.checkin.submitCalls, 1);
      expect(h.events, isEmpty, reason: '存档成功之后才发 —— 这是接线点的顺序');
    });

    test('重试存档成功：补发那一条，且连续天数仍是当天真实份数', () async {
      final h = _Harness();
      h.checkin.submitError = const DataApiException(
        code: 'timeout',
        message: '服务响应超时',
      );
      await h.submitWith(correct: 2);
      expect(h.events, isEmpty);

      h.checkin.submitError = null;
      final run = h.controller.pendingRuns.single;
      final ok = await h.controller.retrySync(run);

      expect(ok, isTrue);
      expect(h.events.length, 1);
      expect((h.events.single as CheckIn).streakDays, 1);
    });
  });

  group('发布器的两道守卫（未注册 = 静默）', () {
    test('PetEventBus 没注册：发布不抛，业务照常常发生', () {
      expect(Get.isRegistered<PetEventBus>(), isFalse, reason: '前置：确实没装');

      // 这一条是本文件最便宜的负对照：守卫判据就是 Get.isRegistered。
      expect(() {
        publishCheckInEvent(streakDays: 7, allCorrect: true);
        publishReadAloudCheckInEvent(logId: 'ra_x');
        publishStudyCompleted(minutes: 30, pointsEarned: 12, topic: '分数比较');
        publishWrongAnswer('分母处理错误');
        publishStreakChanged(streakDays: 0, broken: true);
      }, returnsNormally);
    });

    test('订阅者自己抛异常，也不影响业务：其余订阅者照常收到', () {
      final bus = Get.put(PetEventBus());
      final events = <PetReadOnlyEvent>[];
      bus.subscribe((event) => throw StateError('宠物侧炸了'));
      bus.subscribe(events.add);

      expect(() => publishCheckInEvent(streakDays: 1), returnsNormally);
      expect(events.length, 1, reason: '逐订阅者隔离：一个炸了不拖累别人');
      expect(bus.listenerCount, 2);
    });
  });

  group('未领养零影响', () {
    late _PetModule module;

    setUp(() async {
      // 走 create()：真实装配里 PetController.init() 会先加载台词库，
      // 这里保持同一口径，让「已领养」分支的气泡断言落在真实文案上。
      module = await _PetModule.create();
    });

    test('bus 已注册但 petAdopted=false：事件发出去了，宠物侧一个字段都不动', () {
      final pet = module.pet;
      expect(pet.petAdopted.value, isFalse, reason: '前置：默认未领养');
      // 前置：init() 已把台词库读进来，adopt_1 是真实文案（不是省略号）。
      // 事件前后都断言这句没变 —— 「零影响」= 一个字段都不动。
      expect(pet.bubbleText.value, '你好呀……我可以住在这里吗？',
          reason: '前置：init() 加载台词库后先说一句 adopt_1');
      expect(pet.streakDays.value, 3);
      expect(pet.lastStudyMinutes.value, 0);
      expect(pet.feynmanOpen.value, isFalse);
      expect(module.repo.saved, isEmpty, reason: '持久化也不该发生');

      publishCheckInEvent(streakDays: 7, allCorrect: true);
      publishStudyCompleted(minutes: 45, pointsEarned: 12, topic: '分数比较');
      publishWrongAnswer('分母处理错误');
      publishStreakChanged(streakDays: 0, broken: true);

      // 总线确实收到了 —— 否则上面那条「没反应」只是因为没人听，是假阳性。
      expect(module.bus.listenerCount, 1);
      expect(pet.streakDays.value, 3, reason: 'CheckIn 被首行 return 挡掉了');
      expect(pet.lastStudyMinutes.value, 0);
      expect(pet.yesterdayStudyMinutes.value, 0);
      expect(pet.todayTopic.value, isEmpty);
      expect(pet.lastWrongType.value, isEmpty);
      expect(pet.bubbleText.value, '你好呀……我可以住在这里吗？',
          reason: '事件不该凭空改动这句初始气泡');
      expect(pet.feynmanOpen.value, isFalse);
      expect(module.repo.saved, isEmpty, reason: '未领养时 _persist 是空操作');
    });

    test('正对照：同一批事件在已领养状态下确实改变了宠物状态', () {
      final pet = module.pet;
      pet.previewAdopted();
      expect(pet.petAdopted.value, isTrue, reason: '前置：正对照组已领养');

      publishStudyCompleted(minutes: 45, pointsEarned: 12, topic: '分数比较');
      expect(pet.lastStudyMinutes.value, 45);
      expect(pet.todayTopic.value, '分数比较');

      // 刻意避开 7/14/30：那三个里程碑走的是另一条分支（streak 气泡），
      // 这里要验证的是「全对 → 开费曼入口」这条路径。
      publishCheckInEvent(streakDays: 8, allCorrect: true);
      expect(pet.streakDays.value, 8);
      expect(pet.feynmanOpen.value, isTrue, reason: '全对 → 开费曼复述入口');

      publishWrongAnswer('分母处理错误');
      expect(pet.lastWrongType.value, '分母处理错误');

      publishStreakChanged(streakDays: 0, broken: true);
      expect(pet.streakDays.value, 0);
      expect(pet.feynmanOpen.value, isFalse, reason: '断签要关掉费曼入口');

      // 任务 #39 后台词库资产已注册，测试环境读得到真实文案：
      // StreakChanged(broken) → hasId('checkin_broke') 为真 → 断签安慰句。
      expect(pet.bubbleText.value, '断了也没关系呀……明天我还在。');
    });
  });

  group('朗读打卡 → ReadAloudCheckIn（一律鼓励）', () {
    late _PetModule module;
    int fishBaseline = 0;

    setUp(() async {
      Get.delete<PetEventBus>();
      module = await _PetModule.create();
      module.pet.previewAdopted();
      fishBaseline = module.pet.ledger.fish.value;
      // 前置：先把上一次的结算语气/费曼入口摆成「非鼓励」状态。
      module.pet.bubbleTone.value = PetCheckinTone.strict;
      module.pet.feynmanOpen.value = true;
    });

    test('打卡成功 → praise 语气 + 朗读鼓励台词；不碰鱼干/连续天数/费曼', () async {
      final pet = module.pet;
      final streakBefore = pet.streakDays.value;
      final rewardsBefore = module.repo.ledgerEntries
          .where((e) => e.type == 'reward')
          .length;

      publishReadAloudCheckInEvent(logId: 'ra_done_1');
      await Future<void>.delayed(Duration.zero);

      const praiseLines = {
        '朗读打卡完成！主人读书的声音真好听，我都听得入迷啦～',
        '又完成一次朗读啦！坚持开口的主人最棒，我给你鼓掌～',
        '今天也认真朗读了，真了不起！我陪主人一起加油～',
        '朗读打卡成功！主人这么努力，我要把你记进小本本夸一夸～',
      };
      expect(pet.bubbleTone.value, PetCheckinTone.praise,
          reason: '朗读不判断对错，一律鼓励档');
      expect(praiseLines.contains(pet.bubbleText.value), isTrue,
          reason: '台词必须来自朗读鼓励池，实际「${pet.bubbleText.value}」');
      expect(pet.lastCheckinQuizId.value, 'ra_done_1',
          reason: '以朗读记录 id 作为演出幂等键');
      expect(pet.feynmanOpen.value, isFalse,
          reason: '朗读不判对错，不该挂「纠正她」入口');
      expect(pet.streakDays.value, streakBefore,
          reason: '朗读不参与打卡连续天数');
      expect(module.pet.ledger.fish.value, fishBaseline,
          reason: '朗读发自己的积分，不走打卡鱼干奖励');
      expect(
        module.repo.ledgerEntries.where((e) => e.type == 'reward').length,
        rewardsBefore,
      );
    });

    test('同一记录 id 台词稳定；换 id 在鼓励池内轮换', () async {
      final pet = module.pet;
      publishReadAloudCheckInEvent(logId: 'ra_same');
      final first = pet.bubbleText.value;
      publishReadAloudCheckInEvent(logId: 'ra_same');
      expect(pet.bubbleText.value, first, reason: '同一 logId 重建不换句');

      final seen = <String>{};
      for (var i = 0; i < 12; i++) {
        publishReadAloudCheckInEvent(logId: 'ra_cycle_$i');
        seen.add(pet.bubbleText.value);
      }
      expect(seen.length, 4, reason: '12 个 id 应覆盖鼓励池 4 句');
    });
  });

  group('断签委屈 → StreakChanged(broken)', () {
    // 本组 harness 的时钟固定在 2026-11-16 20:00；「昨天」= 2026-11-15。
    CheckinQuiz doneOn(String id, String quizDate, DateTime? submittedAt) =>
        CheckinQuiz(
          id: id,
          quizDate: quizDate,
          studentId: 'stu_1',
          status: 'done',
          questions: const [],
          submittedResult: CheckinSubmitResult(
            quizId: id,
            score: 1,
            total: 2,
            items: const [],
            submittedAt: submittedAt,
          ),
        );

    test('最近一次完成早于昨天 → 发一条 StreakChanged(broken:true) 且连续天数归零',
        () async {
      final h = _Harness(doneQuizzes: [
        doneOn('ck_old', '2026-11-14', DateTime(2026, 11, 14, 19)),
      ]);
      await h.controller.load(studentId: 'stu_1');

      final broken = h.events.whereType<StreakChanged>().toList();
      expect(broken.length, 1, reason: '整页只该触发一次委屈');
      expect(broken.single.broken, isTrue);
      expect(broken.single.streakDays, 0);
    });

    test('昨天交过卷 → 不算断签（仍连续）', () async {
      final h = _Harness(doneQuizzes: [
        doneOn('ck_y', '2026-11-15', DateTime(2026, 11, 15, 21)),
      ]);
      await h.controller.load(studentId: 'stu_1');

      expect(h.events.whereType<StreakChanged>(), isEmpty);
    });

    test('今天交过卷 → 不发委屈', () async {
      final h = _Harness(doneQuizzes: [
        doneOn('ck_t', '2026-11-16', DateTime(2026, 11, 16, 8)),
      ]);
      await h.controller.load(studentId: 'stu_1');

      expect(h.events.whereType<StreakChanged>(), isEmpty);
    });

    test('没有任何完成记录 → 新用户不该一进门就委屈', () async {
      final h = _Harness();
      await h.controller.load(studentId: 'stu_1');

      expect(h.events.whereType<StreakChanged>(), isEmpty);
    });

    test('老服务端缺 submittedAt：退回出题日判，仍早于昨天 → 委屈', () async {
      final h = _Harness(doneQuizzes: [
        doneOn('ck_legacy', '2026-11-14', null),
      ]);
      await h.controller.load(studentId: 'stu_1');

      expect(h.events.whereType<StreakChanged>().single.broken, isTrue);
    });

    test('交卷成功 → CheckIn 解除委屈，不再是伤心', () async {
      final m = await _PetModule.create();
      m.pet.previewAdopted();

      publishStreakChanged(streakDays: 0, broken: true);
      expect(m.pet.mood, PetMood.sad);
      expect(m.pet.bubbleText.value, '断了也没关系呀……明天我还在。');

      publishCheckInEvent(streakDays: 1, allCorrect: false);
      expect(m.pet.streakDays.value, 1);
      expect(m.pet.mood, isNot(PetMood.sad),
          reason: '交卷成功要解除委屈态（现有测试项里最接近「打卡」的入口）');
    });
  });

  group('台词库：真实资产（任务 #39 之后）', () {
    test('load() 读到 6 池 60 条；byId 命中认主台词，占位符按记忆槽渲染', () async {
      final repo = DialogueRepository();
      await repo.load();

      expect(repo.isLoaded, isTrue, reason: 'pubspec 已登记资产，测试环境能读到');
      // 认主仪式关键台词：保证每次一致，且 {name} 用记忆槽渲染。
      // _render 只替换 memo 里存在的键 —— memo 为空时 {name} 保持字面量，
      // 这是「占位符不渲染」的既有口径（§9.5 模板 + 运行时渲染）。
      expect(repo.byId('adopt_3', const {}),
          '从今以后，你就是我的主人啦！{name}，请多指教！',
          reason: 'memo 无 name 时占位符保持字面量，不吞整句');
      expect(repo.byId('adopt_3', const {'name': '小九'}),
          '从今以后，你就是我的主人啦！小九，请多指教！');
      expect(repo.hasId('checkin_win_1'), isTrue);
      expect(repo.hasId('不存在的id'), isFalse);
      // 全对欢呼台词（§9.5 硬编码，零 AI）
      expect(repo.byId('checkin_win_1', const {}), '哇——全对！主人好厉害！');
    });

    test('选句：checkin_win 唯一匹配句重复返回；fallback 场景 24h 内换句', () async {
      final repo = DialogueRepository();
      await repo.load();

      // trigger=checkin_win（全对结算）→ 只匹配 checkin_win_1 一句。
      // 24h 去重排除它后 candidates 为空 → 回退保留 source（L97-98 的兜底），
      // 于是同一句原样重复 —— 「唯一匹配句重复返回」是真实口径，不是 bug。
      final win = repo.pick('checkin', const {}, trigger: 'checkin_win');
      expect(win, '哇——全对！主人好厉害！');
      final win2 = repo.pick('checkin', const {}, trigger: 'checkin_win');
      expect(win2, win, reason: '池里没有第二句可换，重复返回是既定口径');

      // 有 fallback 的场景才谈得上「24h 内换句」：
      // checkin_result 匹配 result_1/result_2。第 1 次命中 checkin_result_fb
      // （显式指定且未用 → 直达）；第 2 次 fb 被 24h 排除 →
      // withData 仍是两句模板（_hasAllPlaceholders 只查模板占位符 key 是否
      // 在 memo 中，与 memo 内容无关，两句都在），_seq 已被第 1 次推到 2，
      // 2 % 2 = 0 → 命中 withData[0] = checkin_result_2。
      final first = repo.pick(
        'checkin',
        const {},
        trigger: 'checkin_result',
        fallbackId: 'checkin_result_fb',
      );
      expect(first, '今天辛苦啦，休息一下吧。');
      final second = repo.pick(
        'checkin',
        const {},
        trigger: 'checkin_result',
        fallbackId: 'checkin_result_fb',
      );
      expect(second, '今天复习了 {minutes} 分钟，我们慢慢来，不着急。',
          reason: 'fb 被 24h 排除 → 回退 withData，_seq 实例级计数决定命中句');
    });
  });

  // 「台词库缺失时的降级」拆到了独立文件 test/pet_dialogue_degradation_test.dart：
  // rootBundle 是 CachingAssetBundle（按 key 缓存成功结果），本文件多个用例
  // load() 之后缓存已被填上，通道 mock 模拟「资产不存在」会被缓存命中绕过。
  // 独立测试文件 = 独立 isolate = 空缓存，mock 才真正生效。

  group('打卡联动奖励 → 宠物侧鱼干流水', () {
    // 任务 #6 判据：打卡/复习完成后宠物侧按 PetConfig 公式发鱼干，
    // 落 pet_ledger（type='reward'、wallet='fish'），流水主键 id 直接承载
    // 防重键（'$kRewardPrefix$key'）—— 同一事件第二次到达被主键去重吞掉。
    //
    // 本组必须走 `_PetModule.create()` 的真实装配（bus → ledger → controller
    // + init()），否则 onReadOnlyEvent 的订阅者根本不存在，断言全是假阳性。
    // 组 setUp 里先 `Get.delete<PetEventBus>()`：前序组的 bus 残留着旧
    // PetController 订阅者（bus 无 dispose 清理，Get.reset 也清不掉），
    // 不重建的话旧 controller 也会响应事件、污染本组的流水断言。

    late _PetModule module;
    int fishBaseline = 0;

    setUp(() async {
      Get.delete<PetEventBus>();
      module = await _PetModule.create();
      module.pet.previewAdopted();
      expect(module.pet.petAdopted.value, isTrue, reason: '前置：已领养');
      // previewAdopted() 会先把评审壳基线（fish=50）摆进内存，
      // 发奖断言因此按「基线 + 增量」计，不猜绝对值。
      fishBaseline = module.pet.ledger.fish.value;
      expect(fishBaseline, 50, reason: '前置：评审壳基线 50 鱼干');
    });

    /// 发事件后冲刷 microtask 队列：onReadOnlyEvent 里发奖走
    /// `unawaited(...creditFishOnce...)`，测试环境没有事件循环，
    /// `await Duration.zero` 足以让整条链落完库。
    Future<void> flush() => Future<void>.delayed(Duration.zero);

    List<PetLedgerEntry> rewards() =>
        module.repo.ledgerEntries.where((e) => e.type == 'reward').toList();

    test('已领养 + 打卡事件 → 基础鱼干入账，防重键即流水主键', () async {
      publishCheckInEvent(streakDays: 1, quizId: 'ck_x');
      await flush();

      final entries = rewards();
      expect(entries.length, 1, reason: '一份卷只发一条');
      final e = entries.single;
      expect(e.wallet, 'fish');
      expect(e.amount, 10, reason: '基础 10（checkInFish），全对加成另算');
      expect(e.id, 'r_pet-checkin-ck_x', reason: '防重键 = r_ + checkInKey');
      expect(module.pet.ledger.fish.value, fishBaseline + 10);
    });

    test('同一份卷重发事件 → 主键去重，不重复发', () async {
      publishCheckInEvent(streakDays: 1, quizId: 'ck_x');
      await flush();
      expect(rewards().length, 1, reason: '前置：第一次已发');

      // 同一 quizId 第二次到达：creditFishOnce 撞主键（_FakePetRepo 模拟
      // 真库 ConflictAlgorithm.ignore 的幂等语义）→ 返回 false，鱼干不动。
      publishCheckInEvent(streakDays: 1, quizId: 'ck_x');
      await flush();

      expect(rewards().length, 1, reason: '防重键命中，流水表不重复');
      expect(module.pet.ledger.fish.value, fishBaseline + 10);
    });

    test('全对 → 基础 + 加成共 15 鱼干，仍只一条流水', () async {
      publishCheckInEvent(streakDays: 1, allCorrect: true, quizId: 'ck_all');
      await flush();

      final entries = rewards();
      expect(entries.length, 1);
      expect(entries.single.amount, 15, reason: 'checkInFish 10 + allCorrect 5');
      expect(entries.single.id, 'r_pet-checkin-ck_all');
      expect(module.pet.ledger.fish.value, fishBaseline + 15);
    });

    test('里程碑 7 → 基础 + 里程碑奖励，且终身只发一次', () async {
      publishCheckInEvent(streakDays: 7, quizId: 'ck_7');
      await flush();

      final entries = rewards();
      expect(entries.length, 2, reason: '基础 + 里程碑各一条');
      final base = entries.firstWhere((e) => e.id == 'r_pet-checkin-ck_7');
      expect(base.amount, 10);
      final milestone = entries.firstWhere((e) => e.id == 'r_pet-milestone-7');
      expect(milestone.amount, 20, reason: 'streakMilestoneFish[7]');
      expect(module.pet.ledger.fish.value, fishBaseline + 30);

      // 同一里程碑换个 quizId 再发：里程碑键不含 quizId → 终身只发一次。
      publishCheckInEvent(streakDays: 7, quizId: 'ck_7b');
      await flush();

      expect(
        rewards().where((e) => e.id == 'r_pet-milestone-7').length,
        1,
        reason: '里程碑键只认 streakDays，不随事件重复',
      );
      expect(module.pet.ledger.fish.value, fishBaseline + 40);
    });

    test('未领养负对照：事件发出去了，流水表一条 reward 都没有', () async {
      // 本组 setUp 已领养；这里临时关掉再验证首行守卫。
      module.pet.petAdopted.value = false;
      publishCheckInEvent(streakDays: 1, quizId: 'ck_no');
      await flush();

      expect(rewards(), isEmpty,
          reason: 'onReadOnlyEvent 首行 petAdopted 守卫挡掉整条发奖链');
      expect(module.pet.ledger.fish.value, fishBaseline,
          reason: '未领养时连 fish 都不动');
    });

    test('复习奖励：默认系数 0 静默；配置下发后按公式发、一份卷只发一次', () async {
      // 默认系数 0（现状语义）：复习不发鱼干。
      expect(module.pet.ledger.config.reviewFishPerPoint, 0);
      publishStudyCompleted(minutes: 30, pointsEarned: 12, paperId: 'p_1');
      await flush();
      expect(rewards(), isEmpty, reason: '系数 0 = 静默，不是 bug');

      // 家长端配置下发（1 分 = 1 鱼干）：12 分 → 12 鱼干。
      module.pet.ledger.configRx.value =
          module.pet.ledger.config.copyWith(reviewFishPerPoint: 100);
      publishStudyCompleted(minutes: 30, pointsEarned: 12, paperId: 'p_1');
      await flush();

      final entries = rewards();
      expect(entries.length, 1);
      expect(entries.single.amount, 12, reason: '12 × 100 ~/ 100');
      expect(entries.single.id, 'r_pet-study-p_1', reason: '防重键带 paperId');
      expect(module.pet.ledger.fish.value, fishBaseline + 12);

      // 同一份卷重发：主键去重，不重复发。
      publishStudyCompleted(minutes: 30, pointsEarned: 12, paperId: 'p_1');
      await flush();
      expect(rewards().length, 1);
      expect(module.pet.ledger.fish.value, fishBaseline + 12);
    });

    test('无 quizId 降级：每次事件都发，不与任何键相撞', () async {
      // 发布器不带 quizId（例如测试手发的 CheckIn）→ checkInKey 返回空串
      // → creditFishOnce 降级成 creditFish（无防重键，每事件都发）。
      publishCheckInEvent(streakDays: 1);
      await flush();
      expect(rewards().length, 1);
      expect(rewards().single.id, isNot(startsWith('r_')),
          reason: '降级走 creditFish，id 是 pr_<微秒> 不承载防重键');

      publishCheckInEvent(streakDays: 1);
      await flush();
      expect(rewards().length, 2, reason: '无键可撞，第二次照发');
      expect(module.pet.ledger.fish.value, fishBaseline + 20);
    });
  });

  group('复习结算 → StudyCompleted / WrongAnswer', () {
    test('写了答案的一轮：发 StudyCompleted，带本轮真实得分', () async {
      final ctx = await _ReviewContext.create();
      final events = record(ctx.bus);

      final composed = await ctx.composeFor('rm_study_1');
      final graded = await ctx.controller.submitPaper(
        paperId: composed.paperId,
        results: {composed.item.id: PaperItemResult.correct},
        answers: {composed.item.id: composed.item.answerKey},
      );
      expect(graded.op.ok, isTrue, reason: graded.op.message);

      final study = events.whereType<StudyCompleted>().toList();
      expect(study.length, 1);
      expect(study.single.topic, isNotEmpty);
      // 分钟数取本轮批改耗时，同一毫秒内完成 → 兜到 0。
      // 断言 0 而不是 `>= 0`：负数被兜底这件事本身就是要钉住的。
      expect(study.single.minutes, 0);
      expect(
        study.single.pointsEarned,
        greaterThanOrEqualTo(0),
        reason: '查不到账本时如实报 0，不编一个数',
      );
    });

    test('全自评一轮（只标对错、没写答案）：不发 StudyCompleted', () async {
      final ctx = await _ReviewContext.create();
      final events = record(ctx.bus);

      final composed = await ctx.composeFor('rm_self_1');
      final graded = await ctx.controller.submitPaper(
        paperId: composed.paperId,
        results: {composed.item.id: PaperItemResult.wrong},
      );
      expect(graded.op.ok, isTrue, reason: graded.op.message);
      expect(graded.failCount, 1);

      expect(
        events.whereType<StudyCompleted>(),
        isEmpty,
        reason: '整轮的分要求至少一道题写了答案，那一轮才广播',
      );
    });

    test('判错回炉：发 WrongAnswer，带学生自己写的错因', () async {
      final ctx = await _ReviewContext.create();
      final events = record(ctx.bus);

      final composed = await ctx.composeFor('rm_wrong_1');
      final graded = await ctx.controller.submitPaper(
        paperId: composed.paperId,
        results: {composed.item.id: PaperItemResult.wrong},
        answers: {composed.item.id: '通分错了'},
      );
      expect(graded.op.ok, isTrue, reason: graded.op.message);
      expect(graded.backToPoolCount, 1);

      final wrong = events.whereType<WrongAnswer>().toList();
      expect(wrong.length, 1);
      expect(
        wrong.single.wrongType,
        '分母处理错误',
        reason: '错因优先于知识点 —— 它更贴近「错在哪」',
      );
    });

    test('全对毕业的那一轮：不发 WrongAnswer', () async {
      final ctx = await _ReviewContext.create();
      final events = record(ctx.bus);

      final composed = await ctx.composeFor('rm_wrong_2');
      final graded = await ctx.controller.submitPaper(
        paperId: composed.paperId,
        results: {composed.item.id: PaperItemResult.correct},
        answers: {composed.item.id: composed.item.answerKey},
      );
      expect(graded.op.ok, isTrue, reason: graded.op.message);

      expect(events.whereType<WrongAnswer>(), isEmpty);
    });
  });
}

// =====================================================================
// 打卡侧的假仓库与脚手架
// =====================================================================

/// 打卡假仓库：与真服务端同口径按作答判分，另带一个 `submitError` 钩子
/// 用来构造「卷没存上」。判分口径抄 `test/checkin_points_test.dart`。
///
/// `serverScoreOverride` 模拟「服务端复算与本机判分不一致」：真链路里
/// 服务端存档带自己的分数，`_store` 以它为准覆盖本机结果。
class _FakeCheckinRepo implements CheckinRepository {
  _FakeCheckinRepo({this.doneQuizzes = const []});

  static const int questions = 2;

  /// 「已完成」那一页返回什么（断签判据只读这一页，按交卷时间倒序）。
  final List<CheckinQuiz> doneQuizzes;

  int submitCalls = 0;
  CheckinQuiz? lastQuiz;
  Object? submitError;

  /// 非 null 时，submit 直接返回这个分数（其余按作答判分口径构造明细）。
  int? serverScoreOverride;

  @override
  Future<List<CheckinSubjectSummary>> subjectSummaries({String? studentId}) async =>
      const <CheckinSubjectSummary>[];

  @override
  Future<CheckinQuizPage> getQuizzes({
    String? studentId,
    CheckinQuizStatus status = CheckinQuizStatus.all,
    String subject = '',
    int limit = 0,
    int offset = 0,
  }) async {
    if (status != CheckinQuizStatus.done) {
      return const CheckinQuizPage(items: [], total: 0, hasMore: false);
    }
    final items = offset >= doneQuizzes.length
        ? const <CheckinQuiz>[]
        : doneQuizzes.skip(offset).take(limit > 0 ? limit : doneQuizzes.length).toList();
    return CheckinQuizPage(
      items: items,
      total: doneQuizzes.length,
      hasMore: limit > 0 && offset + items.length < doneQuizzes.length,
    );
  }

  @override
  Future<List<CheckinSeed>> loadSeeds({String? studentId, String? subject}) async =>
      const <CheckinSeed>[];

  @override
  Future<CheckinQuiz> generate({
    String? studentId,
    required String quizDate,
    String subject = '数学',
    int count = 5,
    List<String> knowledgePoints = const [],
    String difficulty = '',
  }) async {
    final quiz = CheckinQuiz(
      id: 'ck_test',
      studentId: studentId ?? 'stu_1',
      quizDate: quizDate,
      subject: subject,
      questions: [
        for (var i = 0; i < questions; i++)
          CheckinQuestion(
            stem: '第 ${i + 1} 题',
            options: const ['1', '2', '3', '4'],
            answer: i == 0 ? 'B' : 'C',
            knowledge: '有理数',
            type: CheckinQuestionType.choice,
          ),
      ],
    );
    lastQuiz = quiz;
    return quiz;
  }

  @override
  Future<CheckinSubmitResult> submit({
    required String quizId,
    required Map<int, String> picked,
  }) async {
    submitCalls += 1;
    final failure = submitError;
    if (failure != null) throw failure;
    final quiz = lastQuiz!;
    var score = 0;
    final items = <CheckinItemResult>[];
    for (var i = 0; i < quiz.questions.length; i++) {
      final answer = quiz.questions[i].answer;
      final got = (picked[i] ?? '').toUpperCase();
      final ok = got == answer.toUpperCase();
      if (ok) score += 1;
      items.add(
        CheckinItemResult(index: i, picked: got, answer: answer, correct: ok),
      );
    }
    final override = serverScoreOverride;
    if (override != null) {
      // 服务端复算与本机不一致：以 override 为准重摆明细。
      final serverItems = <CheckinItemResult>[];
      for (var i = 0; i < quiz.questions.length; i++) {
        serverItems.add(
          CheckinItemResult(
            index: i,
            picked: i < override ? 'B' : 'A',
            answer: quiz.questions[i].answer,
            correct: i < override,
          ),
        );
      }
      return CheckinSubmitResult(
        quizId: quizId,
        score: override,
        total: quiz.questions.length,
        items: serverItems,
      );
    }
    return CheckinSubmitResult(
      quizId: quizId,
      score: score,
      total: quiz.questions.length,
      items: items,
    );
  }
}

/// 打卡侧脚手架：一个固定时钟 + 总线上挂一个录制订阅者。
///
/// bus 必须 `Get.put` 进 GetX —— 发布器的守卫是 `Get.isRegistered<PetEventBus>()`，
/// 只 `new` 一个不注册，事件根本不会发出来（「未注册 = 静默」的负对照
/// 在「发布器的两道守卫」组里单独验证）。
class _Harness {
  _Harness({List<CheckinQuiz> doneQuizzes = const []})
      : checkin = _FakeCheckinRepo(doneQuizzes: doneQuizzes),
        bus = Get.put(PetEventBus()) {
    bus.subscribe(_capture);
    // PointController 完全脱离数据库：本文件不测发分，只要它别炸。
    // `to` 的兜底是 `Get.put(PointController())`，没有真库时会在
    // queryPointRules 上抛 —— 被 _awardCheckinPoints 的 catch 吞掉，
    // 于是「发了分没有」这类相邻判据会静默失真。显式注册一个干净实例。
    Get.put(PointController(repository: _EmptyPointRepo()));
    controller = CheckinController(
      repository: checkin,
      clock: () => DateTime(2026, 11, 16, 20),
      points: Get.find<PointController>(),
    );
  }

  final _FakeCheckinRepo checkin;
  final PetEventBus bus;
  late final CheckinController controller;

  final List<PetReadOnlyEvent> events = [];

  void _capture(PetReadOnlyEvent event) => events.add(event);

  /// 发起一组并交卷。返回「是否已存到服务端」（不是「是否判出了结果」）。
  Future<bool> submitWith({int correct = 2}) async {
    await controller.start(studentId: 'stu_1', count: _FakeCheckinRepo.questions);
    final run = controller.pendingRuns.single;
    for (var i = 0; i < _FakeCheckinRepo.questions; i++) {
      controller.pick(run, i, i < correct ? (i == 0 ? 'B' : 'C') : (i == 0 ? 'A' : 'D'));
    }
    return controller.submit(run);
  }
}

// =====================================================================
// 宠物侧的假仓库与脚手架
// =====================================================================

/// 宠物持久化的假仓库。**记下每一次 savePetState**，因为「未领养时
/// 一个字都不写」正是那道结构性保证的全部含义。
///
/// 任务 #6 起同时记 pet_ledger 流水（[ledgerEntries]），并模拟
/// pet_repository 的主键语义：同 id 再 insert 返回 false
/// （真库是 `ConflictAlgorithm.ignore`，任务 #6 的防重判据靠它）。
class _FakePetRepo implements PetRepository {
  PetState? state;
  final List<PetState> saved = [];
  final List<PetLedgerEntry> ledgerEntries = [];

  @override
  Future<PetState?> queryPetState(String studentId, {String? petId}) async {
    if (state == null || state!.studentId != studentId) return null;
    if (petId != null && state!.petId != petId) return null;
    return state;
  }

  @override
  Future<List<PetState>> queryAllPetStates(String studentId) async =>
      (state != null && state!.studentId == studentId) ? <PetState>[state!] : const <PetState>[];

  @override
  Future<void> savePetState(PetState value) async {
    saved.add(value);
    state = value;
  }

  @override
  Future<List<PetLedgerEntry>> queryPetLedger(String studentId) async =>
      List<PetLedgerEntry>.of(ledgerEntries);

  @override
  Future<bool> insertPetLedger(PetLedgerEntry entry) async {
    if (ledgerEntries.any((e) => e.id == entry.id)) return false;
    ledgerEntries.add(entry);
    return true;
  }

  @override
  Future<void> replacePetData(String studentId, List<PetState> states,
      List<PetLedgerEntry> entries) async {
    state = states.isEmpty ? null : states.first;
    ledgerEntries
      ..clear()
      ..addAll(entries);
  }
}

class _EmptyPointRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async =>
      const <PointLedgerEntry>[];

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
  }) async => null;

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}
}

/// 把宠物模块按真实顺序装起来：bus → ledger → controller。
///
/// 顺序不是随便定的 —— [PetController] 构造时 `Get.find` 后两者。
class _PetModule {
  _PetModule() {
    bus = Get.put(PetEventBus());
    final ledger = Get.put(
      PointsLedger(
        repository: repo,
        studentId: () => 'stu_001',
      ),
    );
    pet = Get.put(
      PetController(
        ledger: ledger,
        bus: bus,
        dialogues: DialogueRepository(),
        repository: repo,
        studentId: () => 'stu_001',
      ),
    );
  }

  /// 与真实装配同口径：构造后补跑 [PetController.init]
  /// （加载台词库 → 从假仓库恢复状态 → 刷新账本 → 初始气泡）。
  ///
  /// 只用于需要「宠物侧已经活起来」的判据（正对照、断签安慰句）；
  /// 「未领养零影响」的负对照不依赖 init()，两者互不牵连。
  static Future<_PetModule> create() async {
    final m = _PetModule();
    await m.pet.init();
    return m;
  }

  late final PetEventBus bus;
  late final PetController pet;
  final repo = _FakePetRepo();
}

// =====================================================================
// 复习侧的脚手架（走真库，与 review_closed_loop_test 同一条装配）
// =====================================================================

class _ReviewContext {
  _ReviewContext._({
    required this.bus,
    required this.controller,
    required this._student,
  });

  static Future<_ReviewContext> create() async {
    final auth = Get.find<AuthController>();
    auth.currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000001',
      role: 'student',
      avatar: '👦',
    );

    final student = StudentController(
      aiCheckDelay: Duration.zero,
      imageStorage: LocalImageStorageService(useMemory: true),
    );
    await student.loadData();

    final bus = Get.put(PetEventBus());
    final controller = ReviewController(
      student: student,
      exporter: FakeExporter(),
      ai: SimulatedAiDataSource(),
    );
    await controller.loadReviewData();
    return _ReviewContext._(bus: bus, controller: controller, student: student);
  }

  final PetEventBus bus;
  final ReviewController controller;
  final StudentController _student;

  /// 造一条错题（错因固定为「分母处理错误」，与 `review_closed_loop_test` 同口径）
  /// 并组一份只含它的卷子。
  Future<({String paperId, ReviewPaperItem item})> composeFor(
    String mistakeId, {
    String knowledgePoint = '分数比较',
  }) async {
    await DatabaseService.instance.insertReviewMistake(
      ReviewMistake(
        id: mistakeId,
        subject: '数学',
        title: '分数比较题',
        questionBody: '比较 3/4 和 2/3 的大小，写出比较过程。',
        originalAnswer: '3/4 > 2/3',
        wrongReason: '分母处理错误',
        knowledgePoint: knowledgePoint,
        wrongCount: 1,
        lastWrongAt: DateTime.now(),
        studentId: 'stu_001',
        createdAt: DateTime.now(),
        state: ReviewState.pending,
      ),
    );
    await _student.loadData();

    final compose = await controller.composeAndPrintPaper(
      mistakeIds: [mistakeId],
    );
    expect(compose.ok, isTrue, reason: compose.message);
    final paperId = controller.activePaper.value!.id;
    final items = await controller.openPaper(paperId);
    expect(items.length, 1);
    return (paperId: paperId, item: items.first);
  }
}