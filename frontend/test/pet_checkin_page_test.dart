import 'dart:math';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/models/checkin_models.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/student/checkin_page.dart';
import 'package:easy_learn_app/pet/data/dialogue_repository.dart';
import 'package:easy_learn_app/pet/data/pet_asset_store.dart';
import 'package:easy_learn_app/pet/data/pet_defs.dart';
import 'package:easy_learn_app/pet/domain/event_bus.dart';
import 'package:easy_learn_app/pet/domain/events.dart';
import 'package:easy_learn_app/pet/domain/pet_controller.dart';
import 'package:easy_learn_app/pet/domain/points_ledger.dart';
import 'package:easy_learn_app/pet/models/pet_ledger_entry.dart';
import 'package:easy_learn_app/pet/models/pet_state.dart';
import 'package:easy_learn_app/pet/pages/pet_home_page.dart';
import 'package:easy_learn_app/pet/repositories/pet_repository.dart';
import 'package:easy_learn_app/pet/services/pet_speech.dart';
import 'package:easy_learn_app/pet/theme/pet_theme.dart';
import 'package:easy_learn_app/pet/widgets/pet_checkin_overlay.dart';
import 'package:easy_learn_app/repositories/checkin_repository.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:easy_learn_app/services/checkin_question_parser.dart';
import 'package:easy_learn_app/widgets/checkin_result_paper_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 打卡页 × 萌宠的**表现层接线**判据（§9.4）。
///
/// 与 `pet_event_wiring_test.dart` 的分工：那边证明业务把事件发出来了、
/// 未领养时宠物侧一个字段都不动；本文件证明**界面**真的把它画出来了，
/// 而且不该出现的地方一个像素都没有：
///
///  * 宠物模块未注册 → 打卡页照常渲染，守卫不抛 not found；
///  * 已注册未领养 → 组件在树上但收缩为零像素；
///  * 已领养学生 → 待完成详情出现陪伴条；交卷后宠物从屏幕右边缘爬出浮层；
///  * 未同步的成绩不弹出（CheckIn 事件还没发，气泡还是旧的）；
///  * 家长视角不渲染（同一台设备可能残留上一账号的宠物状态）；
///  * 断签委屈：最近一次完成早于昨天 → 加载时发 StreakChanged → 页面显示
///    安慰句。
///
/// 另有三组「屏幕边缘爬出演出」判据：纯函数幅度表、widget 逐帧真的在动、
/// 三档语气台词 / 随机形状彩色话框 / ✗ 关闭 / 点宠物进互动页。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(Get.reset);

  void registerStudent() {
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000003',
      role: 'student',
      avatar: '🧑',
    );
  }

  void registerParent() {
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'par_001',
      name: '李妈妈',
      phone: '13800000002',
      role: 'parent',
      avatar: '👩',
    );
    Get.put<ParentController>(ParentController())
      ..boundStudents.assignAll(const [ParentChild(id: 'stu_001', name: '林小宇')])
      ..selectedStudentId.value = 'stu_001';
  }

  /// 注册宠物模块三件套（与 `ensurePetModules` 同顺序），可选直接置为已领养。
  ///
  /// ⚠️ 必须走 [WidgetTester.runAsync]：`pet.init()` 会经 rootBundle 读台词资产，
  /// 而 rootBundle 是跨用例缓存的 —— 在 FakeAsync 区内创建/等待它，第二个
  /// `testWidgets` 复用上一用例的缓存 Future 时会永远挂住（实测）。
  Future<PetController> registerPet(
    WidgetTester tester, {
    bool adopted = false,
    Random? emergeRandom,
  }) async {
    final pet = await tester.runAsync(() async {
      Get.put(PointController(repository: _EmptyPointRepo()));
      final bus = Get.put(PetEventBus());
      final petRepo = _FakePetRepo();
      final ledger = Get.put(
        PointsLedger(repository: petRepo, studentId: () => 'stu_001'),
      );
      final pet = Get.put(
        PetController(
          ledger: ledger,
          bus: bus,
          dialogues: DialogueRepository(),
          repository: petRepo,
          studentId: () => 'stu_001',
          emergeRandom: emergeRandom,
        ),
      );
      await pet.init();
      if (adopted) pet.previewAdopted();
      return pet;
    });
    return pet!;
  }

  CheckinQuiz quizOf({
    required String id,
    required bool done,
    bool allCorrect = true,
    bool synced = true,
    DateTime? submittedAt,
  }) {
    final questions = [
      const CheckinQuestion(
        stem: '1 + 1 = ?',
        options: ['1', '2'],
        answer: 'B',
        knowledge: '',
        type: CheckinQuestionType.choice,
      ),
    ];
    return CheckinQuiz(
      id: id,
      studentId: 'stu_001',
      quizDate: '2026-11-16',
      subject: '数学',
      status: done ? 'done' : 'pending',
      questions: questions,
      submittedResult: done
          ? CheckinSubmitResult(
              quizId: id,
              score: allCorrect ? 1 : 0,
              total: 1,
              items: [
                CheckinItemResult(
                  index: 0,
                  picked: allCorrect ? 'B' : 'A',
                  answer: 'B',
                  correct: allCorrect,
                ),
              ],
              synced: synced,
              submittedAt: submittedAt ?? DateTime(2026, 11, 16, 8),
            )
          : null,
    );
  }

  Future<void> pumpPage(
    WidgetTester tester,
    _FakeCheckinRepo repo, {
    DateTime? now,
  }) async {
    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: '/checkin',
        getPages: [
          GetPage(
            name: '/checkin',
            page: () => CheckinPage(
              repository: repo,
              clock: () => now ?? DateTime(2026, 11, 16, 20),
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 点开清单里的「数学」那一份，进入详情态。
  ///
  /// ⚠️ 必须 `.first`：清单态的色块与 `_TaskTile` 都渲染整词「数学」，
  /// 摆多份卷时 `find.text('数学')` 命中多个，`tap` 会抛 too many。
  /// 未完成在上、详情态也在最前，`.first` 就是清单里第一份。
  Future<void> openMathRun(WidgetTester tester) async {
    await tester.tap(find.text('数学').first);
    await tester.pumpAndSettle();
  }

  /// 演出层是否已挂载。声明在 [answerAndSubmit] 之前 —— Dart 局部函数
  /// 体内不能引用后面声明的局部函数。
  bool findsEmerge() => find.byKey(kPetEmergeOverlayKey).evaluate().isNotEmpty;

  /// 答题 → 交卷：与真孩子完全同一条路径
  /// （`_QuizBody` 选选项 → `controller.submit` → `_store` → 发 `CheckIn`）。
  ///
  /// 演出档位与台词语气读的是控制器的**派生态**
  /// （`bubbleTone`/`feynmanOpen`/`streakDays`），
  /// 只有走这条真值路径它们才会被赋值。绕过去直接加载「已交卷」的卷，
  /// `CheckIn` 事件根本不会发 —— 档位判不出来，判据就成了假绿。
  ///
  /// [allCorrect] 决定点哪个选项：题目是 choice（1 + 1 = ?，选项 1/2，
  /// 答案 B = 2）。点 '2' → picked 'B' → 全对；点 '1' → picked 'A' → 错。
  ///
  /// 交卷后**不做整体 pumpAndSettle**：那会把 pending 微任务与 unawaited
  /// Future 一路驱动到静，整段演出可能在采第一帧之前就播完了 ——
  /// 采帧时序由调用方自己定。
  ///
  /// [settle] = 交卷后先逐帧泵到演出层挂载（`[diagSubmitFlow]` 实测：
  /// `result.synced` 第 0 帧就写进去了，但演出层的挂载还要等
  /// `_store` 尾部那串 await —— 两次 `award` + `_publishPetCheckin` ——
  /// 逐微任务推进，约一帧才到）。演出层的挂载条件就是
  /// `run.result.value!.synced`，所以泵到它出现 = 整条链走完。
  /// 起演就在挂载那一帧，挂载后紧接着采第一帧即可。
  Future<void> answerAndSubmit(
    WidgetTester tester, {
    required bool allCorrect,
    bool settle = false,
  }) async {
    await tester.tap(find.text(allCorrect ? '2' : '1'));
    await tester.pump();
    await tester.tap(find.text('交卷'));
    if (settle) {
      // 最多 10 帧：实测 1 帧就够，留余量防将来链路变长。
      for (var i = 0; i < 10 && !findsEmerge(); i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // 浮层在帧后回调里插入，紧接的 forward() 还要一帧才排上 ticker。
      await tester.pump();
    }
  }

  /// 已领养 + **真实交卷**（全对/非全对由答题正确性决定）+ 点开那一份，
  /// 返回宠物控制器。
  ///
  /// 演出档位由控制器派生态决定（[petEmergeLevelOf]），所以档位在这里
  /// **不注入**：改档位 = 改控制器（发一条 `CheckIn`），组件照实演。
  /// 测试要守的是「组件真的在动」，不是「测试会摆档位」。
  ///
  /// ⚠️ 卷必须以**未完成**加载：`_store` 只在交卷路径上跑，`CheckIn`
  /// 事件也是在那里发出的。直接摆一份 `done` 的卷 = 事件从未发生，
  /// `feynmanOpen` 恒 false，档位判据（488 行那组）全部假绿/假红。
  Future<PetController> settleAdoptedRun(
    WidgetTester tester, {
    required bool allCorrect,
    int todayDone = 0,
    String? activePetId,
    Random? emergeRandom,
  }) async {
    registerStudent();
    final pet =
        await registerPet(tester, adopted: true, emergeRandom: emergeRandom);
    if (activePetId != null) pet.activePetId.value = activePetId;
    // `todayDone` 份**今天已交**的卷 + 一份 pending。
    //
    // 为什么要预置已交的：`_computeStreakDays` 数的是「今天完成了几份」，
    // 而 `petEmergeLevelOf` 的里程碑判据就是它。预置 6 份 + 这次交 1 份
    // = 7 天 ⇒ 里程碑档；只放一份 pending 时恒为 1 ⇒ 全对/普通档。
    final quizzes = <CheckinQuiz>[
      for (var i = 0; i < todayDone; i++)
        quizOf(id: 'ck_done_$i', done: true),
      quizOf(id: 'ck_1', done: false),
    ];
    await pumpPage(tester, _FakeCheckinRepo(quizzes: quizzes));
    await openMathRun(tester);
    await answerAndSubmit(tester, allCorrect: allCorrect, settle: true);
    expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget,
        reason: '前置：屏幕边缘演出浮层已挂载');
    return pet;
  }

  Finder imagesIn(Type widgetType) => find.descendant(
        of: find.byType(widgetType),
        matching: find.byType(Image),
      );

  /// 演出层里每一处平移**当前那一帧**的偏移，顺序固定为 **[头像, 气泡]**。
  ///
  /// 浮层里两处平移：头像一个（`Transform.translate(offset: tr.offset)`）、
  /// 气泡一个（`Offset(tr.offset.dx * 0.5, tr.offset.dy)`，注释原话
  /// 「气泡跟着头像一起动」）。**dy 恒相等** —— 两条一起断言才守得住这条设计：
  /// 只测头像的话，气泡忘了挂位移照样绿。
  ///
  /// ⚠️ [Transform.translate] 存的是 `transform` 矩阵，没有 `.offset` 字段
  /// （那是 `CompositedTransformTarget` 才有的）。平移量在矩阵第 4 列，
  /// 按 `storage` 取：下标 12/13 = dx/dy。
  ///
  /// ⚠️ 树上有**第三个** `Transform`：头像外面那圈 `Transform.rotate`
  /// （弹跳倾角）。不排掉的话 `.first` 会取错人，采到的「位移」是倾角
  /// 算出来的伪值，判据就红在「宠物根本没动」而不是红在真正要守的地方。
  ///
  /// 排它的判据用 **`alignment`**。flutter `basic.dart` 里
  /// `Transform.translate` 的构造写死 `origin = null, alignment = null`；
  /// `Transform.rotate` 的默认参数是 `alignment = Alignment.center`。
  /// 只有这两处构造路径，所以 `t.alignment == null` 精确等于「这处是平移」。
  ///
  /// ⚠️ **矩阵形状分不开**：`Transform.rotate(angle: 0)` 走
  /// `_computeRotation` 的 `radians == 0.0` 快路径，直接返回
  /// `Matrix4.identity()` —— 与零位移平移同形。弹跳倾角恰好在部分帧为 0，
  /// 靠矩阵判别会在那些帧上把 rotate 误当平移采进来（采到 3 个而非 2 个）。
  /// 反过来 `m[10]` 也不能当判据：`setIdentity` 与 `_createZRotation`
  /// 都显式把 `m[10]` 置 1，两者恒为 1.0。
  ///
  /// ⚠️ `origin == null` 也不能用：`Transform.rotate` 的 `origin`
  /// 同样是 null（只有 `alignment` 是 center）。也不用 Key ——
  /// [kPetEmergeAvatarKey] 挂在 `GestureDetector` 上、不在 `Transform` 上。
  ///
  /// ⚠️ `Matrix4.storage` 元素类型是 `double`（flutter 一律
  /// `import 'package:vector_math/vector_math_64.dart'`，其 storage 为
  /// `Float64List`），只跟 `0`/`1` 比，别假设别的类型。
  ///
  /// ⚠️ 本文件每条采帧判据**必须先证明采得到**：下面三组都先断言
  /// `transformOffsets(tester).length == 2`。少了这一条，helper 采空时
  /// 红的是 `avatarDx` 里的 `reduce` → `Bad state: No element`，
  /// 看不出是采空还是真的没动。
  List<Offset> transformOffsets(WidgetTester tester) {
    final offsets = <Offset>[];
    for (final t in tester.widgetList<Transform>(find.descendant(
      of: find.byKey(kPetEmergeOverlayKey),
      matching: find.byType(Transform),
    ))) {
      if (t.alignment != null) continue; // 那处是 rotate（倾角），不是平移
      final m = t.transform.storage;
      offsets.add(Offset(m[12], m[13]));
    }
    // 两处按屏幕左右排：气泡在左（Row 里先话框后头像），头像在右。
    offsets.sort((a, b) => a.dx.compareTo(b.dx));
    return offsets;
  }

  /// 头像与气泡的纵向偏移（向上为负）。[0] 是头像、[1] 是气泡。
  ///
  /// 两者 dy 恒等，所以这一组里任何一个数非零 = 整段演出真的在上下动；
  /// 全等则证明气泡确实跟着头像走。
  List<double> avatarDys(WidgetTester tester) => [
        for (final o in transformOffsets(tester)) o.dy,
      ];

  /// 头像那一处的横向偏移（向右为正）。起点在屏幕右边缘外侧 96px。
  ///
  /// 树上两个平移里话框只走一半（dx × 0.5），取绝对值更大的那个才是头像。
  double avatarDx(WidgetTester tester) => transformOffsets(tester)
      .reduce((a, b) => a.dx.abs() >= b.dx.abs() ? a : b)
      .dx;


  group('打卡页 × 萌宠表现层', () {
    testWidgets('宠物模块未注册：打卡页照常渲染，不抛 not found', (tester) async {
      registerStudent();
      await pumpPage(
        tester,
        _FakeCheckinRepo(quizzes: [quizOf(id: 'ck_1', done: true)]),
      );
      await openMathRun(tester);

      expect(find.byType(CheckinResultPaperCard), findsWidgets,
          reason: '前置：已交卷详情正常渲染');
      // 组件仍在树上，但守卫让它们收缩为零像素。
      expect(imagesIn(PetCheckInStrip), findsNothing);
      expect(find.textContaining('积分 +'), findsNothing);
    });

    testWidgets('已注册未领养：陪伴条与演出层都是零像素', (tester) async {
      registerStudent();
      await registerPet(tester, adopted: false);
      await pumpPage(
        tester,
        _FakeCheckinRepo(quizzes: [quizOf(id: 'ck_1', done: true)]),
      );
      await openMathRun(tester);

      expect(find.byType(PetCheckInStrip), findsOneWidget,
          reason: '已接线：组件在树上，只是收缩');
      expect(imagesIn(PetCheckInStrip), findsNothing,
          reason: '未领养时一个像素都不该出现');
      expect(imagesIn(PetCheckInEmerge), findsNothing);
      expect(find.textContaining('积分 +'), findsNothing);
    });

    testWidgets('已领养学生 · 待完成详情：出现陪伴条，还没有结算演出层',
        (tester) async {
      registerStudent();
      final pet = await registerPet(tester, adopted: true);
      await pumpPage(
        tester,
        _FakeCheckinRepo(quizzes: [quizOf(id: 'ck_1', done: false)]),
      );
      await openMathRun(tester);

      expect(imagesIn(PetCheckInStrip), findsOneWidget);
      expect(find.text(pet.bubbleText.value), findsOneWidget,
          reason: '待完成时看得到陪伴条里的台词');
      expect(find.byType(PetCheckInEmerge), findsNothing,
          reason: '还没交卷，结算演出层不该出现');
    });

    testWidgets('已领养学生 · 已交卷：结算卡下方钻出宠物，积分按分值表',
        (tester) async {
      registerStudent();
      await registerPet(tester, adopted: true);
      await pumpPage(
        tester,
        _FakeCheckinRepo(
          quizzes: [quizOf(id: 'ck_1', done: true, allCorrect: true)],
        ),
      );
      await openMathRun(tester);

      expect(imagesIn(PetCheckInStrip), findsOneWidget);
      // 宠物挂在 Overlay 浮层上贴屏幕边缘爬出，不在 PetCheckInEmerge 子树里。
      expect(
        find.descendant(
          of: find.byKey(kPetEmergeOverlayKey),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
      // 默认值：每日练习完成 5 + 全对 5 = 10；鱼干不由打卡发放。
      expect(find.text('积分 +10 · 鱼干 0'), findsOneWidget);
    });

    testWidgets('已领养学生 · 非全对：只有完成那一笔 5 分', (tester) async {
      registerStudent();
      await registerPet(tester, adopted: true);
      await pumpPage(
        tester,
        _FakeCheckinRepo(
          quizzes: [quizOf(id: 'ck_1', done: true, allCorrect: false)],
        ),
      );
      await openMathRun(tester);

      expect(find.text('积分 +5 · 鱼干 0'), findsOneWidget);
    });

    testWidgets('已领养学生 · 成绩未同步：不显示演出层（事件还没发）',
        (tester) async {
      registerStudent();
      await registerPet(tester, adopted: true);
      await pumpPage(
        tester,
        _FakeCheckinRepo(
          quizzes: [quizOf(id: 'ck_1', done: true, synced: false)],
        ),
      );
      await openMathRun(tester);

      expect(imagesIn(PetCheckInStrip), findsOneWidget);
      expect(find.byType(PetCheckInEmerge), findsNothing,
          reason: '未同步时宠物没有收到 CheckIn，不该挂出一句旧气泡');
    });

    testWidgets('家长视角：设备上残留已领养宠物也不渲染宠物组件', (tester) async {
      // 先装宠物（上一账号残留的已领养状态），再登家长 —— 组件必须不出现。
      await registerPet(tester, adopted: true);
      registerParent();
      await pumpPage(
        tester,
        _FakeCheckinRepo(quizzes: [quizOf(id: 'ck_1', done: true)]),
      );
      await openMathRun(tester);

      expect(find.byType(CheckinResultPaperCard), findsWidgets,
          reason: '前置：家长端成绩回放正常');
      expect(find.byType(PetCheckInStrip), findsNothing);
      expect(find.byType(PetCheckInEmerge), findsNothing);
    });

    testWidgets('断签委屈：最近一次完成早于昨天 → 页面显示安慰句', (tester) async {
      registerStudent();
      final pet = await registerPet(tester, adopted: true);
      await pumpPage(
        tester,
        _FakeCheckinRepo(
          quizzes: [
            quizOf(
              id: 'ck_old',
              done: true,
              submittedAt: DateTime(2026, 11, 14, 19),
            ),
          ],
        ),
        now: DateTime(2026, 11, 16, 20),
      );

      // 进页面 load 成功后就已广播 StreakChanged(broken:true)。
      expect(pet.mood, PetMood.sad);
      await openMathRun(tester);

      expect(find.text('断了也没关系呀……明天我还在。'), findsWidgets);
      expect(pet.portraitAsset, contains('_sad'));
    });
  });

  // ==================================================================
  // 结算卡钻出演出：三档幅度分级
  // ==================================================================
  //
  // 判据分两层，各管各的失效方式：
  //
  //  * **纯函数层**（本组）：`PetEmergeMetrics.transformOf` 给什么 t 就出
  //    什么值。弹跳峰值只有 1 帧宽，在 widget 树上采帧极易采到峰值两侧，
  //    变成「时好时坏的假绿」；纯函数没有这层噪声。而且「弹跳只给全对和
  //    里程碑」这条需求的真值**就是那张表** —— 表对了组件照演一定对，
  //    表错了组件演得再花也白搭。
  //  * **widget 层**（下面那组）：纯函数全对也不能证明组件真的在动 ——
  //    `AnimationController` 只是 `Listenable`，不挂监听就没人重建，
  //    宠物会整段演完才「啪」地出现一次。那组用例逐帧读树上的
  //    [Transform]，专治这一种坏法。
  group('结算卡钻出演出：幅度按档位分级（纯函数）', () {
    test('普通档只钻出不弹跳', () {
      expect(PetEmergeMetrics.bounceOf(PetEmergeLevel.normal), Duration.zero,
          reason: '「弹跳只给全对和里程碑」的字面实现就是这一行');
      expect(PetEmergeMetrics.bounceUpOf(PetEmergeLevel.normal), 0);
      // 总时长 = 滑入 + 归位，中间没有弹跳段。
      expect(
        PetEmergeMetrics.totalOf(PetEmergeLevel.normal),
        PetEmergeMetrics.slideIn + PetEmergeMetrics.settle,
      );

      // 逐帧扫一遍：整段演出的纵向位移必须恒为 0（只横移，不上下跳）。
      for (var i = 0; i <= 100; i++) {
        final tr = PetEmergeMetrics.transformOf(
            PetEmergeLevel.normal, i / 100);
        expect(tr.offset.dy, 0, reason: '普通档 t=${i / 100} 出现了纵向位移');
        expect(tr.tilt, 0, reason: '普通档 t=${i / 100} 出现了倾角');
      }
    });

    test('全对档弹一下，幅度小于里程碑', () {
      expect(PetEmergeMetrics.bounceOf(PetEmergeLevel.allCorrect),
          PetEmergeMetrics.bounceAllCorrect);
      expect(PetEmergeMetrics.bounceUpOf(PetEmergeLevel.allCorrect), 14.0);

      final peak = _peakUp(PetEmergeLevel.allCorrect).offset.dy;
      expect(peak, lessThan(0), reason: '向上为负（y 轴朝下）');
      expect(
          peak,
          greaterThan(
              -PetEmergeMetrics.bounceUpOf(PetEmergeLevel.allCorrect) - 0.01),
          reason: '峰值不该超过配置幅度');
      expect(
        PetEmergeMetrics.bounceUpOf(PetEmergeLevel.allCorrect),
        lessThan(PetEmergeMetrics.bounceUpOf(PetEmergeLevel.milestone)),
        reason: '里程碑是更低频的高光，弹得必须更明显',
      );
    });

    test('里程碑档弹得最高、跳得最久', () {
      expect(PetEmergeMetrics.bounceUpOf(PetEmergeLevel.milestone), 22.0);
      expect(
        PetEmergeMetrics.bounceOf(PetEmergeLevel.milestone),
        greaterThan(PetEmergeMetrics.bounceOf(PetEmergeLevel.allCorrect)),
      );
      final peak = _peakUp(PetEmergeLevel.milestone).offset.dy.abs();
      final allCorrectPeak =
          _peakUp(PetEmergeLevel.allCorrect).offset.dy.abs();
      expect(peak, greaterThan(allCorrectPeak),
          reason: '里程碑峰值必须高于全对峰值');
    });

    test('起跳与落地都在零位：sin(π·t) 保证两端归零', () {
      for (final level in PetEmergeLevel.values) {
        // 弹跳段两端的 t（占总时长比例）。
        final total = PetEmergeMetrics.totalOf(level).inMilliseconds.toDouble();
        final slideEnd = PetEmergeMetrics.slideIn.inMilliseconds / total;
        final bounceEnd =
            (PetEmergeMetrics.slideIn + PetEmergeMetrics.bounceOf(level))
                    .inMilliseconds /
                total;
        if (bounceEnd <= slideEnd) continue; // 普通档没有弹跳段。

        // 弹跳段起点：位移为 0（滑入刚结束，还没起跳）。
        final start =
            PetEmergeMetrics.transformOf(level, slideEnd + 1e-9);
        expect(start.offset.dy.abs(), lessThan(0.5),
            reason: '$level 起跳瞬间不该已经在半空');
        // 弹跳段终点：落回零位。
        final end = PetEmergeMetrics.transformOf(level, bounceEnd - 1e-9);
        expect(end.offset.dy.abs(), lessThan(0.5),
            reason: '$level 落地瞬间不该还悬着');
        // 归位段：整段恒为零位。
        final settled =
            PetEmergeMetrics.transformOf(level, (bounceEnd + 1) / 2);
        expect(settled.offset, Offset.zero, reason: '$level 归位后必须静止');
        expect(settled.tilt, 0);
      }
    });

    test('演出时长单调递增：里程碑 > 全对 > 普通', () {
      expect(
        PetEmergeMetrics.totalOf(PetEmergeLevel.milestone),
        greaterThan(PetEmergeMetrics.totalOf(PetEmergeLevel.allCorrect)),
      );
      expect(
        PetEmergeMetrics.totalOf(PetEmergeLevel.allCorrect),
        greaterThan(PetEmergeMetrics.totalOf(PetEmergeLevel.normal)),
      );
    });
  });

  group('结算卡钻出演出：widget 层真的在动', () {
    testWidgets('全对档：逐帧读得到位移 —— 宠物真的在钻、在弹', (tester) async {
      final pet = await settleAdoptedRun(tester, allCorrect: true);

      // 档位判据是派生态，不是测试造的：全对 → 控制器已置 feynmanOpen，
      // 且今天不是里程碑天 → 演出档位必须是全对档。
      expect(pet.feynmanOpen.value, isTrue);
      expect(petEmergeLevelOf(pet), PetEmergeLevel.allCorrect);

      // 采帧前先证明「采得到」：浮层里应当恰好两处纯平移（头像 + 气泡）。
      // 少了这一条，下面所有断言都会在空列表上抛 Bad state，
      // 红在「helper 采空」而不是红在真正要守的地方。
      expect(transformOffsets(tester).length, 2,
          reason: '浮层里应采到头像与气泡两处平移');

      final total = PetEmergeMetrics.totalOf(PetEmergeLevel.allCorrect);

      // ① 起演第一帧：宠物还在结算卡右边缘**外侧**。一挂载就站在终点，
      //    说明整段滑入被跳过了（组件只是「啪」地出现一次）。
      await tester.pump();
      expect(
        avatarDx(tester),
        greaterThan(PetEmergeMetrics.slideOver - 1),
        reason: 't=0 应停在右边缘外侧 ${PetEmergeMetrics.slideOver}px',
      );
      expect(avatarDys(tester), everyElement(0),
          reason: '滑入段只横移不上下跳，纵向此刻必须是零');

      // ② 滑入段必须连续采到不同的位置 —— 这是「有人在驱动逐帧重建」的
      //    直接证据。`AnimationController` 只是 `Listenable`，不挂监听
      //    就没人重建；那种坏法在这里表现为「位移只出现在首帧和末帧」。
      //
      //    采到 t = slideIn（滑入刚结束）为止：此刻 easeOutBack 已收敛到 1，
      //    位移归零，而弹跳段起点同样是零 —— 两端都为零，这一段稳。
      final slideFrames = <double>[];
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 70));
        slideFrames.add(avatarDx(tester));
      }
      expect(slideFrames.toSet().length, greaterThan(2),
          reason: '滑入段应采到多个不同位置，实际只有 $slideFrames');
      expect(
        slideFrames.every((x) => x.abs() <= PetEmergeMetrics.slideOver + 1),
        isTrue,
        reason: '横向不该越过 [0, slideOver] 区间（$slideFrames）',
      );

      // ③ 弹跳段：纵向必须真的离开零位，且**两处**（头像 + 气泡）一起动。
      //    只测头像的话，气泡忘了挂位移照样绿 —— 那是「宠物跳了、话没跟着跳」。
      //
      //    采样区间取弹跳段的 [1/4, 3/4]：sin(π·t) 在这段里离两端最远，
      //    采到的峰值必然明显大于起跳/落地那两帧的零。
      final bounceFrames = <double>[];
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 70));
        final dys = avatarDys(tester);
        expect(dys[0], dys[1],
            reason: '气泡的 dy 必须与头像相等（第 $i 次采样）');
        bounceFrames.addAll(dys);
      }
      expect(bounceFrames.any((dy) => dy < -1), isTrue,
          reason: '全对档弹跳段应出现向上的位移，实际采到 $bounceFrames');
      expect(
        bounceFrames.every(
            (dy) => dy > -PetEmergeMetrics.bounceUpOf(PetEmergeLevel.allCorrect) - 0.5),
        isTrue,
        reason: '弹跳幅度不该超过配置值 ${PetEmergeMetrics.bounceUpOf(PetEmergeLevel.allCorrect)}px（$bounceFrames）',
      );

      // ④ 整段演完必须回到零位 —— 与静态 [PetCheckInResultLine] 逐像素一致。
      await tester.pump(total - const Duration(milliseconds: 420) + const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(transformOffsets(tester), everyElement(Offset.zero),
          reason: '演出结束后必须静止在零位');
      // 真交卷会发鱼干奖励，_toastMsg 挂了 2s 的 Future.delayed；
      // pumpAndSettle 不等这种非帧定时器，测试结束前必须把它冲掉。
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('多形象随机：猫小九弹层按随机抽中额外形象（seed=0 → 非头像那张）',
        (tester) async {
      final x = petDefById('xiaojiu')!;
      expect(x.allPortraits.first, 'assets/images/猫小九/猫小九.png');
      expect(x.allPortraits[1], 'assets/images/猫小九/毛茸茸.png');
      // 前置：Random(0) 在全部形象里抽到的不是第 0 张（头像）——
      // 这样「固定回头像」的实现会显示头像，判据才有意义。
      final idx = Random(0).nextInt(x.allPortraits.length);
      expect(idx, isNot(0), reason: 'Random(0) 首抽 index=$idx，必须不是头像');
      final expected = x.allPortraits[idx];
      await settleAdoptedRun(
        tester,
        allCorrect: true,
        activePetId: 'xiaojiu',
        emergeRandom: Random(0),
      );

      final avatar = tester.widget<Image>(find.descendant(
        of: find.byKey(kPetEmergeOverlayKey),
        matching: find.byType(Image),
      ));
      final provider = avatar.image as PetAssetImage;
      expect(provider.asset, expected,
          reason: '随机抽中第 $idx 张形象（$expected）时应显示它，不能固定回头像图');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('普通档：只爬行不弹跳 —— 纵向起伏不超过爬行幅度', (tester) async {
      final pet = await settleAdoptedRun(tester, allCorrect: false);

      // ⚠️ 判据是**演出档位**，不是 `feynmanOpen == false`。
      //
      // `feynmanOpen` 是宠物控制器的持久状态，上一个用例（全对档）把它置了
      // true，而 `registerPet` 走 `pet.init()` → `_restoreFromDb` 只恢复
      // pet_state 行，不重置这个内存态 —— 直接断 `isFalse` 会被上一个用例
      // 的残留染红。`petEmergeLevelOf` 才是「这一刻演哪一档」的真值。
      expect(pet.streakDays.value, 1,
          reason: '前置：今天只完成了这一份（普通档的另一个前提是没到里程碑天）');
      expect(petEmergeLevelOf(pet), PetEmergeLevel.normal);

      // 整段演出按 70ms 一帧扫过去（普通档总时长 720ms）。
      // 爬出动作本身带「一步一颠」的起伏（≤ crawlBob），但不做弹跳；
      // 同时**必须**采到横向位移 —— 否则「没弹跳」可能只是整段动画没跑。
      const step = Duration(milliseconds: 70);
      final total = PetEmergeMetrics.totalOf(PetEmergeLevel.normal);
      final dys = <double>[];
      final dxs = <double>[];
      for (var i = 0; i < total.inMilliseconds ~/ step.inMilliseconds; i++) {
        await tester.pump(step);
        dys.addAll(avatarDys(tester));
        dxs.add(avatarDx(tester));
      }

      expect(dys.every((dy) => dy.abs() <= PetEmergeMetrics.crawlBob + 0.5),
          isTrue,
          reason: '普通档只爬行不弹跳，纵向起伏不该超过 ${PetEmergeMetrics.crawlBob}，实际 $dys');
      expect(dxs.any((x) => x > 1), isTrue,
          reason: '普通档仍应有横向钻出（否则「没弹跳」只是动画没跑）');
      expect(dxs.every((x) => x.abs() <= PetEmergeMetrics.slideOver + 1), isTrue);

      await tester.pumpAndSettle();
      expect(transformOffsets(tester), everyElement(Offset.zero));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('里程碑档：真值路径也能演得更久更高（不走 debugLevel）',
        (tester) async {
      // 7 天 = 里程碑。**不手动 publish**：档位由控制器的派生态判出来
      // （`_computeStreakDays` 数「今天完成了几份」），预置 6 份今天已交的
      // 卷 + 交掉这一份 = 7。手动 publish 也能绿，但那条路证明不了
      // 「真孩子连打卡 7 天时会看到里程碑演出」。
      final pet = await settleAdoptedRun(
        tester,
        allCorrect: true,
        todayDone: 6,
      );

      expect(pet.streakDays.value, 7,
          reason: '前置：今天完成 7 份 ⇒ 里程碑天');
      expect(petEmergeLevelOf(pet), PetEmergeLevel.milestone,
          reason: '里程碑优先于全对：7 天那天恰好全对，演的必须是里程碑');

      // 里程碑弹跳峰值 -22px，高于全对档的配置上限 -14px。
      // 在里程碑弹跳段中点（滑入 420ms + 弹跳 900ms/2 = 870ms）
      // 直接读树：两处 Transform 的 dy 都应小于 -18px ——
      // 既证明「真的在弹」，又证明「弹得比全对档更高」。
      //
      // ⚠️ 不拿「全对档已结束的时刻（1280ms）还在动」做判据：
      // 里程碑的 1320~1620ms 是归位静止段，那一时刻的位移本就是 0，
      // 那样只会红在「没动」而不是红在「时长分档」。
      await tester.pump(const Duration(milliseconds: 870));
      final dys = avatarDys(tester);
      expect(dys[0], dys[1], reason: '气泡的 dy 必须与头像相等');
      expect(
        dys.every((dy) => dy < -18),
        isTrue,
        reason: '里程碑峰值应超过全对档上限 14px（阈值 18px），实际 $dys',
      );

      await tester.pumpAndSettle();
      expect(transformOffsets(tester), everyElement(Offset.zero));
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('结算爬出弹层：三档语气、彩色形状、交互', () {
    test('wrongCount 分三档选台词：0 崇拜 / 1-2 细致 / ≥3 批评（错 3 归批评）',
        () async {
      await TestWidgetsFlutterBinding.instance.runAsync(() async {
        Get.put(PointController(repository: _EmptyPointRepo()));
        final bus = Get.put(PetEventBus());
        final repo = _FakePetRepo();
        final ledger = Get.put(
          PointsLedger(repository: repo, studentId: () => 'stu_001'),
        );
        final pet = Get.put(
          PetController(
            ledger: ledger,
            bus: bus,
            dialogues: DialogueRepository(),
            repository: repo,
            studentId: () => 'stu_001',
          ),
        );
        await pet.init();
        pet.previewAdopted();

        final poolTexts = <PetCheckinTone, Set<String>>{
          for (final tone in PetCheckinTone.values)
            tone: {
              for (var i = 1; i <= 4; i++)
                pet.dialogues.byId('${petCheckinToneIdPrefix(tone)}_$i', const {}),
            },
        };
        final keywords = <PetCheckinTone, List<String>>{
          PetCheckinTone.praise: ['全对', '满分'],
          PetCheckinTone.careful: ['认真', '细心', '细致', '看清'],
          PetCheckinTone.strict: ['不行', '粗心', '皱眉', '不合格'],
        };
        const cases = <int, PetCheckinTone>{
          0: PetCheckinTone.praise,
          1: PetCheckinTone.careful,
          2: PetCheckinTone.careful,
          3: PetCheckinTone.strict,
          5: PetCheckinTone.strict,
        };
        for (final entry in cases.entries) {
          bus.publish(CheckIn(
            streakDays: 1,
            allCorrect: entry.key == 0,
            quizId: 'ck_w_${entry.key}',
            wrongCount: entry.key,
          ));
          final expected = entry.value;
          expect(petCheckinToneOf(entry.key), expected);
          expect(pet.bubbleTone.value, expected,
              reason: '错 ${entry.key} 题应为 $expected 档');
          final text = pet.bubbleText.value;
          expect(poolTexts[expected]!.contains(text), isTrue,
              reason: '台词必须来自 $expected 池，实际「$text」');
          expect(text.length, lessThanOrEqualTo(40),
              reason: '台词库规矩：每条 ≤40 字');
          expect(
            keywords[expected]!.any(text.contains),
            isTrue,
            reason: '「$text」应带 $expected 档的语气关键词',
          );
        }
      });
    });

    testWidgets('话框形状按 quizId 稳定随机，文字是醒目彩色', (tester) async {
      final shapes = {
        for (var i = 0; i < 24; i++) petBubbleShapeOf('ck_shape_$i'),
      };
      expect(shapes.length, PetBubbleShape.values.length,
          reason: '不同卷应能覆盖全部 ${PetBubbleShape.values.length} 种形状');
      expect(petBubbleShapeOf('ck_same'), petBubbleShapeOf('ck_same'),
          reason: '同一份卷重建不该跳形');

      final pet = await settleAdoptedRun(tester, allCorrect: true);
      await tester.pumpAndSettle();
      final line = tester.widget<Text>(find.descendant(
        of: find.byKey(kPetEmergeOverlayKey),
        matching: find.text(pet.bubbleText.value),
      ));
      expect(line.style?.color, PetTheme.tonePraise,
          reason: '全对档用暖金橙醒目字');
      expect(line.style?.fontFamily, PetTheme.bubbleFont,
          reason: '萌宠说的话用俏皮话框字体');
      expect(line.style?.fontWeight, FontWeight.w800);
      expect(
        find.descendant(
          of: find.byKey(kPetEmergeOverlayKey),
          matching: find.byType(CustomPaint),
        ),
        findsWidgets,
        reason: '浮层里应有画气泡形状的 CustomPaint',
      );
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('刚交卷不闪旧句：等本卷 CheckIn 事件才爬出，台词锁定且放大+配音', (tester) async {
      // 小屏（360×640）也要放得下放大后的萌宠与话框。
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      registerStudent();
      final pet = await registerPet(tester, adopted: true);
      final bus = Get.find<PetEventBus>();
      final spoken = <(String, String)>[];
      var stops = 0;
      PetSpeech.speakForTest = (text, voice) async => spoken.add((text, voice));
      PetSpeech.stopForTest = () async => stops++;
      addTearDown(() {
        PetSpeech.speakForTest = null;
        PetSpeech.stopForTest = null;
      });

      // 旧气泡：上一次别的动作留下的台词，绝不能拿来先演。
      pet.bubbleText.value = '这是上一次的旧台词';
      pet.bubbleTone.value = PetCheckinTone.praise;

      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: PetCheckInEmerge(
            quizId: 'ck_new',
            earnedPoints: 5,
            waitForCheckin: true,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing,
          reason: '本卷 CheckIn 事件还没到：不得拿旧台词先演');
      expect(spoken, isEmpty, reason: '台词没到位前不该出声');

      bus.publish(const CheckIn(
        streakDays: 1,
        allCorrect: true,
        quizId: 'ck_new',
        wrongCount: 0,
      ));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget);
      final line = pet.bubbleText.value;
      expect(find.text(line), findsOneWidget);
      expect(find.text('这是上一次的旧台词'), findsNothing,
          reason: '旧台词不得出现在浮层里');
      expect(spoken, [(line, 'zh-CN-XiaoyiNeural')],
          reason: '用猫玲薇自己的音色念这一句，且只念一次');
      expect(tester.takeException(), isNull, reason: '小屏不得溢出');

      // 头像已放大（用户报 64 太小）。
      final avatar = tester.widget<Image>(find.descendant(
        of: find.byKey(kPetEmergeOverlayKey),
        matching: find.byType(Image),
      ));
      expect(avatar.width, PetEmergeMetrics.avatarSize);
      expect(PetEmergeMetrics.avatarSize, greaterThanOrEqualTo(96));
      // 话框宽度按小屏收缩后仍完整在屏内（不贴出左边缘）。
      final overlayBox = tester.renderObject<RenderBox>(
          find.byKey(kPetEmergeOverlayKey));
      expect(overlayBox.size.width, lessThanOrEqualTo(360));

      // 演出中别的 CheckIn 事件改了 bubbleText，也不许换掉正在显示的这句。
      bus.publish(const CheckIn(
        streakDays: 1,
        allCorrect: false,
        quizId: 'ck_other',
        wrongCount: 2,
      ));
      await tester.pump();
      expect(find.text(line), findsOneWidget,
          reason: '演出中的台词已锁定，不被其它事件中途改字');
      expect(find.text(pet.bubbleText.value), findsNothing);

      // ✗ 关掉浮层要停声，不能再念。
      await tester.tap(find.byTooltip('关闭萌宠弹层'));
      await tester.pump();
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing);
      expect(stops, greaterThanOrEqualTo(1), reason: '关闭浮层要停掉配音');
      await tester.pump(const Duration(seconds: 2));
    });

    test('配音音色按图鉴绑定：猫玲薇少女音 / 猫小九少年音', () {
      expect(petDefById('cat')!.voice, 'zh-CN-XiaoyiNeural');
      expect(petDefById('xiaojiu')!.voice, 'zh-CN-YunxiaNeural');
      expect(PetSpeech.voiceForPet('cat'), 'zh-CN-XiaoyiNeural');
      expect(PetSpeech.voiceForPet('xiaojiu'), 'zh-CN-YunxiaNeural');
    });

    testWidgets('✗ 只关本次弹出：浮层消失，showCompanionOverlay 不变',
        (tester) async {
      final pet = await settleAdoptedRun(tester, allCorrect: true);
      await tester.pumpAndSettle();
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget);

      await tester.tap(find.byTooltip('关闭萌宠弹层'));
      await tester.pumpAndSettle();
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing);
      expect(pet.showCompanionOverlay.value, isTrue,
          reason: '只关本次弹出，不动陪伴层总开关');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('点萌宠形象进入互动界面（PetHomePage）', (tester) async {
      await settleAdoptedRun(tester, allCorrect: true);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kPetEmergeAvatarKey));
      // PetHomePage 有持续动画，不能 pumpAndSettle（会超时）。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(PetHomePage), findsOneWidget);
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing,
          reason: '进互动页时本次浮层要收掉');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('陪伴条 ✗ 只收起本次：总开关不变，交卷后照样爬出来（回归）',
        (tester) async {
      registerStudent();
      final pet = await registerPet(tester, adopted: true);
      await pumpPage(
        tester,
        _FakeCheckinRepo(quizzes: [quizOf(id: 'ck_strip', done: false)]),
      );
      await openMathRun(tester);
      expect(imagesIn(PetCheckInStrip), findsOneWidget);

      await tester.tap(find.byTooltip('隐藏陪伴条'));
      await tester.pumpAndSettle();
      expect(imagesIn(PetCheckInStrip), findsNothing,
          reason: '点了 ✗ 本次陪伴条收起');
      expect(pet.showCompanionOverlay.value, isTrue,
          reason: '不得把全局总开关关掉（旧 bug：关了以后永远出不来）');

      await answerAndSubmit(tester, allCorrect: true, settle: true);
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget,
          reason: '收起陪伴条不影响结算时从屏幕边缘爬出');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));

      // 退回清单再进来：陪伴条要回来，不能一直隐身。
      await tester.tap(find.byTooltip('返回列表'));
      await tester.pumpAndSettle();
      await openMathRun(tester);
      expect(imagesIn(PetCheckInStrip), findsOneWidget,
          reason: '重新进入详情，陪伴条应恢复');
    });

    testWidgets('✗ 关掉浮层后，重新进入该份卷仍会再爬出来（回归）', (tester) async {
      await settleAdoptedRun(tester, allCorrect: true);
      await tester.pumpAndSettle();
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget);

      await tester.tap(find.byTooltip('关闭萌宠弹层'));
      await tester.pumpAndSettle();
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing);

      await tester.tap(find.byTooltip('返回列表'));
      await tester.pumpAndSettle();
      await openMathRun(tester);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget,
          reason: '关闭只对当次生效，重新进入还要出来');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('换一份卷（同一位置复用 State）也要重新爬出，不困在关闭态',
        (tester) async {
      registerStudent();
      await registerPet(tester, adopted: true);
      final quizId = ValueNotifier<String>('ck_a');
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<String>(
            valueListenable: quizId,
            builder: (_, id, _) =>
                PetCheckInEmerge(quizId: id, earnedPoints: 5),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget,
          reason: '前置：第一份卷爬出来了');

      await tester.tap(find.byTooltip('关闭萌宠弹层'));
      await tester.pumpAndSettle();
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing);

      quizId.value = 'ck_b';
      await tester.pump();
      await tester.pump();
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget,
          reason: '新卷必须重新爬出（旧 bug：didUpdateWidget 没清幂等键）');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      quizId.dispose();
    });
  });
  group('结算卡钻出演出：档位判据', () {
    test('里程碑优先于全对：7 天那天恰好全对，演的是里程碑', () async {
      await TestWidgetsFlutterBinding.instance.runAsync(() async {
        Get.put(PointController(repository: _EmptyPointRepo()));
        final bus = Get.put(PetEventBus());
        final repo = _FakePetRepo();
        final ledger = Get.put(
          PointsLedger(repository: repo, studentId: () => 'stu_001'),
        );
        final pet = Get.put(
          PetController(
            ledger: ledger,
            bus: bus,
            dialogues: DialogueRepository(),
            repository: repo,
            studentId: () => 'stu_001',
          ),
        );
        await pet.init();
        pet.previewAdopted();

        // 默认配置下 7 天既是里程碑、又恰好全对。控制器那一支的
        // if / else if 顺序决定「里程碑压过全对」，演出判据必须同构。
        bus.publish(
          const CheckIn(streakDays: 7, allCorrect: true, quizId: 'ck_7'),
        );
        expect(pet.streakDays.value, 7);
        expect(petEmergeLevelOf(pet), PetEmergeLevel.milestone,
            reason: '7/14/30 天说「连续 N 天」，演就该是里程碑');

        // 非里程碑天 + 全对 → 全对档。
        bus.publish(
          const CheckIn(streakDays: 5, allCorrect: true, quizId: 'ck_5'),
        );
        expect(petEmergeLevelOf(pet), PetEmergeLevel.allCorrect);

        // 非里程碑天 + 非全对 → 普通档。
        bus.publish(
          const CheckIn(streakDays: 4, allCorrect: false, quizId: 'ck_4'),
        );
        expect(pet.feynmanOpen.value, isFalse);
        expect(petEmergeLevelOf(pet), PetEmergeLevel.normal);
      });
    });

    test('里程碑天跟着配置走：改配置里的天数，演出档位一起改', () async {
      await TestWidgetsFlutterBinding.instance.runAsync(() async {
        Get.put(PointController(repository: _EmptyPointRepo()));
        final bus = Get.put(PetEventBus());
        final repo = _FakePetRepo();
        final ledger = Get.put(
          PointsLedger(repository: repo, studentId: () => 'stu_001'),
        );
        final pet = Get.put(
          PetController(
            ledger: ledger,
            bus: bus,
            dialogues: DialogueRepository(),
            repository: repo,
            studentId: () => 'stu_001',
          ),
        );
        await pet.init();
        pet.previewAdopted();

        // 默认：3 天不是里程碑。
        bus.publish(
          const CheckIn(streakDays: 3, allCorrect: false, quizId: 'ck_3'),
        );
        expect(petEmergeLevelOf(pet), PetEmergeLevel.normal);

        // 家长端把里程碑改到 3 天 —— 发奖与演出必须一起改，
        // 否则会出现「发了鱼干却没有任何演出」。
        ledger.configRx.value = ledger.config.copyWith(
          streakMilestoneFish: const {3: 20},
        );
        bus.publish(
          const CheckIn(streakDays: 3, allCorrect: false, quizId: 'ck_3b'),
        );
        expect(petEmergeLevelOf(pet), PetEmergeLevel.milestone);
      });
    });
  });
}

/// 扫过整段演出，返回纵向位移最大（最靠上）的那一帧。
///
/// 步长 1/2000 ≈ 0.5ms，比任何一帧都细 —— 峰值不会被步长吃掉。
({Offset offset, double tilt}) _peakUp(PetEmergeLevel level) {
  var best = PetEmergeMetrics.transformOf(level, 0);
  for (var i = 0; i <= 2000; i++) {
    final tr = PetEmergeMetrics.transformOf(level, i / 2000);
    if (tr.offset.dy < best.offset.dy) best = tr;
  }
  return best;
}

class _FakeCheckinRepo implements CheckinRepository {
  _FakeCheckinRepo({this.quizzes = const []});

  final List<CheckinQuiz> quizzes;

  @override
  Future<List<CheckinSeed>> loadSeeds({String? studentId, String? subject}) async =>
      const [];

  @override
  Future<List<CheckinSubjectSummary>> subjectSummaries({String? studentId}) async =>
      const [];

  @override
  Future<CheckinQuizPage> getQuizzes({
    String? studentId,
    CheckinQuizStatus status = CheckinQuizStatus.all,
    String subject = '',
    int limit = 0,
    int offset = 0,
  }) async {
    final List<CheckinQuiz> filtered;
    if (status == CheckinQuizStatus.pending) {
      filtered = quizzes.where((q) => q.submittedResult == null).toList();
    } else if (status == CheckinQuizStatus.done) {
      filtered = quizzes.where((q) => q.submittedResult != null).toList();
    } else {
      filtered = quizzes;
    }
    final page = limit > 0
        ? filtered.skip(offset).take(limit).toList()
        : filtered.skip(offset).toList();
    return CheckinQuizPage(
      items: page,
      total: filtered.length,
      hasMore: limit > 0 && offset + page.length < filtered.length,
    );
  }

  @override
  Future<CheckinQuiz> generate({
    String? studentId,
    required String quizDate,
    String subject = '数学',
    int count = 5,
    List<String> knowledgePoints = const [],
    String difficulty = '',
  }) =>
      throw UnimplementedError();

  /// 服务端复算 + 存档。与线上同一条约定：**回一份 `synced: true` 的结果**，
  /// 并且带 `submittedAt`。
  ///
  /// 少了这两样，`CheckinController._store` 会把结果留在 `synced: false`
  /// （本机 `judge` 那一份），页面挂载演出层的条件
  /// `run.result.value!.synced` 就不成立 —— 判据会在「演出层已挂载」
  /// 那一步就红，而不是红在真正要守的地方。
  @override
  Future<CheckinSubmitResult> submit({
    required String quizId,
    required Map<int, String> picked,
  }) async {
    final quiz = quizzes.firstWhere((q) => q.id == quizId);
    final judged = CheckinSubmitResult.judge(
      quizId: quizId,
      questions: quiz.questions,
      picked: picked,
      submittedAt: quiz.submittedResult?.submittedAt ??
          DateTime(2026, 11, 16, 8),
    );
    // `judge` 那一份恒带 `synced: false` —— 它是「本机刚算出来的、还没入库」
    // 的中间态。服务端回传的那一份才把 `synced` 置真。这里必须补上，
    // 否则页面 `if (!isParent && run.result.value!.synced)` 永不成立，
    // 演出层根本不挂载，用例红在「前置」而不是红在真正要守的地方。
    return CheckinSubmitResult(
      quizId: judged.quizId,
      score: judged.score,
      total: judged.total,
      items: judged.items,
      imaSynced: judged.imaSynced,
      synced: true,
      mistakesAdded: judged.mistakesAdded,
      mistakesFailed: judged.mistakesFailed,
      submittedAt: judged.submittedAt,
    );
  }

}

class _FakePetRepo implements PetRepository {
  PetState? state;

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
  Future<void> savePetState(PetState value) async => state = value;

  @override
  Future<List<PetLedgerEntry>> queryPetLedger(String studentId) async => const [];

  @override
  Future<bool> insertPetLedger(PetLedgerEntry entry) async => true;

  @override
  Future<void> replacePetData(String studentId, List<PetState> states,
      List<PetLedgerEntry> entries) async {
    state = states.isEmpty ? null : states.first;
  }
}

class _EmptyPointRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async => const [];

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => const [];

  @override
  Future<void> upsertPointRule(PointRule rule) async {}

  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async => const [];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async =>
      null;

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}
}
