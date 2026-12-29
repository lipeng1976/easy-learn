import 'dart:io';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/read_aloud_controller.dart';
import 'package:easy_learn_app/controllers/student_controller.dart';
import 'package:easy_learn_app/models/study_plan_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/models/workout_model.dart';
import 'package:easy_learn_app/pages/parent/plans_archive_page.dart';
import 'package:easy_learn_app/pages/student/tabs/plan_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/db_test_helper.dart';

/// 2026-12-14 学生端「提升」页三处调整的判据。
///
/// 虫子原话：① 顶部「没有需要执行的学习计划」的方框不要；② 运动计划与学习
/// 计划都放到页底；③ 只显示当前还有效的计划，已完成 / 关闭 / 取消的进
/// 「历史计划」标签，运动计划亦是如此。
///
/// 判据分两层：源码那条钉住**规则不要被搬到别处再写一遍**，页面那条真跑
/// —— 只把卡片从页面删掉也能让源码断言绿，孩子却再也找不到历史计划。
String read(String p) => File(p).readAsStringSync();

/// 只取代码行：注释里引用旧写法不该假红。
String codeOnly(String src) => src
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

StudyPlanModel study(
  String id,
  String title,
  StudyPlanStatus status, {
  bool past = false,
}) =>
    StudyPlanModel(
      id: id,
      title: title,
      content: '每天 20 分钟',
      startAt: DateTime(2026, 10, 1),
      endAt: past ? DateTime(2026, 11, 30) : DateTime(2026, 12, 31),
      type: '综合',
      status: status,
      studentId: 'stu_001',
    );

WorkoutPlan workout(String id, String title, {required bool active}) =>
    WorkoutPlan(
      id: id,
      title: title,
      project: '跳绳',
      weekdays: const ['一', '三', '五'],
      targetMinutes: 15,
      isActive: active,
      studentId: 'stu_001',
    );

/// 让「朗读打卡」卡不碰真库：`load()` 被覆盖成空实现，`logs` 保持空。
///
/// [ReadAloudCard] 的 initState 走 `Get.isRegistered` 分支：先 `Get.put`
/// 一个子类，卡片就会用它。真 [ReadAloudController.load] 会走
/// `queryReadAloudLogs` → sqflite，假时钟下给事务锁挂一颗 10 秒 Timer；
/// 不 stub 掉它，本文件会在全量套件的高并发负载下以「A Timer is still
/// pending」收场（单跑却全绿 —— 症状跟被测内容毫无关系，先被它骗过一轮）。
class _StubReadAloudController extends ReadAloudController {
  _StubReadAloudController();

  @override
  Future<void> load() async {
    error.value = '';
    notice.value = '';
  }
}

/// 注册本文件里三张会读库的卡的无 I/O 替身。
///
/// 三张卡都走 `Get.isRegistered` 分支，[pumpBoost] 在 `pumpWidget` 之前
/// 把它们 put 好，页面挂载时就用桩、不连真库。
void _registerCardStubs() {
  // 朗读卡：覆盖 load() 不碰库。
  Get.put<ReadAloudController>(_StubReadAloudController());
  // 概念训练卡 + 单词卡：桩实现（见 helpers/db_test_helper.dart）。
  registerStubDrillController();
  registerStubWordDrillController();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory? tempDir;

  setUpAll(() async {
    tempDir = await setUpTestDatabase();
  });

  tearDownAll(() async {
    final dir = tempDir;
    if (dir != null) await tearDownTestDatabase(dir);
  });

  setUp(() {
    Get.testMode = true;
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000001',
      role: 'student',
      avatar: '',
    );
  });

  tearDown(Get.reset);

  group('源码判据：规则只有一处', () {
    test('提升页只列有效计划，顶部空方框已去掉', () {
      final src = codeOnly(read('lib/pages/student/tabs/plan_tab.dart'));
      expect(src.contains('activeStudyPlans(controller.studyPlans)'), isTrue,
          reason: '有效计划口径必须来自 plan_archive.dart');
      expect(src.contains('[...controller.studyPlans]'), isFalse,
          reason: '不能再把全部状态平铺到主列表');
      expect(src.contains('今天没有需要执行的学习计划'), isFalse,
          reason: '顶部那个空方框必须消失');
      expect(src.contains("const Text('今天没有需要执行的计划')"), isTrue,
          reason: '下面的学习计划区要如实说今天没有要执行的');
    });

    test('历史入口接共用归档页，不复制第二份状态口径', () {
      final src = codeOnly(read('lib/pages/student/tabs/plan_tab.dart'));
      expect(src.contains('历史计划'), isTrue);
      expect(
        src.contains('PlansArchivePage.open(context, student: controller)'),
        isTrue,
        reason: '学生端只传自己的控制器，归档口径仍只有一份',
      );
      final archive = codeOnly(
        read('lib/pages/parent/plans_archive_page.dart'),
      );
      expect(archive.contains('StudentController? student'), isTrue);
      expect(
        archive.contains("import '../../models/plan_archive.dart';"),
        isTrue,
        reason: '两端必须共用同一份「已结束」口径',
      );
    });

    test('运动区与学习计划区并列且都在页底', () {
      final src = codeOnly(read('lib/pages/student/tabs/plan_tab.dart'));
      final plansAt = src.indexOf('...plans.map(');
      final workoutAt = src.indexOf("_sectionHeader('运动计划', controller)");
      final bannerAt = src.indexOf('_TodayCheckinBanner(controller: controller)');
      expect(plansAt, greaterThan(0));
      expect(
        workoutAt,
        greaterThan(plansAt),
        reason: '运动区要在学习计划卡之后，不能再占首屏',
      );
      expect(bannerAt, lessThan(workoutAt));
      expect(src.contains("_sectionHeader('学习计划', controller)"), isTrue,
          reason: '两类计划必须共用同一个标题行组件，不许各画一份');
      expect(src.contains('const WorkoutEntryCard()'), isFalse,
          reason: '旧的单张运动入口卡已由并列标题行取代');
    });

    test('有效运动计划口径来自 plan_archive.dart', () {
      final src = codeOnly(read('lib/pages/student/tabs/plan_tab.dart'));
      expect(src.contains('activeWorkoutPlans(controller.workoutPlans)'), isTrue,
          reason: '有效运动计划必须复用统一口径，不能就地写 isActive 判断');
      expect(src.contains('_emptyPlanCard()'), isTrue,
          reason: '空态卡必须与学习计划共用一份');
    });
  });

  testWidgets('学生归档页：已结束的才出现，暂停的可恢复', (tester) async {
    final student = Get.put(StudentController(aiCheckDelay: Duration.zero));
    student.studyPlans.assignAll([
      study('s1', '进行中的学习计划', StudyPlanStatus.active),
      study('s2', '已完成的学习计划', StudyPlanStatus.completed),
    ]);
    student.workoutPlans.assignAll([
      workout('w1', '进行中的运动', active: true),
      workout('w2', '已暂停的运动', active: false),
    ]);

    await tester.pumpWidget(
      GetMaterialApp(home: PlansArchivePage(student: student)),
    );
    await tester.pump();

    expect(find.text('已完成的学习计划'), findsOneWidget);
    expect(find.text('已暂停的运动'), findsOneWidget);
    expect(find.text('进行中的学习计划'), findsNothing);
    expect(find.text('进行中的运动'), findsNothing);
    expect(find.text('恢复计划'), findsOneWidget);
  });

  /// [configure] 在 loadData 的异步 I/O 跑完之后才注入测试数据。
  ///
  /// 🔴 必须在之后：StudentController.onInit → loadData 会异步重写
  /// studyPlans / workoutPlans，先 assign 再 pump 会被种子静默覆盖 ——
  /// 页面看着有内容，其实是种子内容，断言于是假绿 / 假红。
  Future<void> pumpBoost(
    WidgetTester tester, {
    void Function(StudentController student)? configure,
  }) async {
    // 页底多了一整个运动区（标题 + 卡 + 入口），视口要够高才真 build 到它。
    tester.view.physicalSize = const Size(1080, 12000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 三张会读库的卡都走 Get.isRegistered 分支：先 put 好无 I/O 的替身，
    // 页面挂载时就用桩、不连真库（见 [_registerCardStubs]）。
    _registerCardStubs();

    await tester.pumpWidget(
      const GetMaterialApp(
        home: Scaffold(body: PlanTab(showWorkoutEntry: true)),
      ),
    );
    await tester.pump();
    // 这几张卡各自读本机状态；sqflite 事务锁的 Timer 要真实 I/O 才推进。
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }

    // StudentController.loadData 在 onInit 里是 fire-and-forget：上面那几轮
    // 80ms 未必等得到它。sqflite 的事务锁 Timer（database_mixin 的
    // txnSynchronized，10 秒）只能被假时钟推进烧掉 —— runAsync 不会取消
    // 已在 fakeAsync 下创建的 Timer，「再发一股 loadData」也救不了第一股
    // 挂上的 Timer（queryWishes 那条就是实例）。兜底办法是推进假时钟，
    // 与 focus_quick_checkin_test 的 settleDbTimers 同款双保险。
    // configure 仍须放在这之后：loadData 尾段会异步重写 studyPlans /
    // workoutPlans，先注入会被种子静默覆盖。
    final student = Get.find<StudentController>();
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();

    configure?.call(student);
    await tester.pump();
  }

  testWidgets('提升页：有效计划显示，已结束的不在主页，空框不再出现', (tester) async {
    Get.put(StudentController(aiCheckDelay: Duration.zero));
    await pumpBoost(tester, configure: (student) {
      student.studyPlans.assignAll([
        study('s1', '进行中的学习计划', StudyPlanStatus.active, past: true),
        study('s2', '已完成的学习计划', StudyPlanStatus.completed, past: true),
      ]);
      // 显式清空：控制器可能带本机种子运动计划，不能让它混进这条断言。
      student.workoutPlans.assignAll([]);
    });

    expect(find.text('进行中的学习计划'), findsOneWidget);
    expect(find.text('已完成的学习计划'), findsNothing,
        reason: '已结束的计划只能从历史入口进');
    expect(find.text('今天没有需要执行的学习计划'), findsNothing,
        reason: '页顶空框必须消失');
  });

  testWidgets('两类计划都空时同一句话出现两次，两个历史入口都能进归档', (tester) async {
    Get.put(StudentController(aiCheckDelay: Duration.zero));
    await pumpBoost(tester, configure: (student) {
      student.studyPlans.assignAll([
        study('s2', '已完成的学习计划', StudyPlanStatus.completed, past: true),
      ]);
      student.workoutPlans.assignAll([
        workout('w2', '已暂停的运动', active: false),
      ]);
    });

    expect(find.text('今天没有需要执行的计划'), findsNWidgets(2),
        reason: '运动区空态与学习计划是同一句话');
    expect(find.text('今天没有需要执行的学习计划'), findsNothing);
    expect(find.text('历史计划'), findsNWidgets(2));

    await tester.tap(find.text('历史计划').first);
    await tester.pumpAndSettle();
    expect(find.text('已结束的计划'), findsOneWidget);
    expect(find.text('已完成的学习计划'), findsOneWidget);
    expect(find.text('已暂停的运动'), findsOneWidget);
  });

  testWidgets('运动计划与学习计划并列：有效运动列出、暂停的不列', (tester) async {
    Get.put(StudentController(aiCheckDelay: Duration.zero));
    await pumpBoost(tester, configure: (student) {
      student.studyPlans.assignAll([
        study('s1', '进行中的学习计划', StudyPlanStatus.active, past: true),
      ]);
      student.workoutPlans.assignAll([
        workout('w1', '有效的运动计划', active: true),
        workout('w2', '已暂停的运动计划', active: false),
      ]);
    });

    expect(find.text('学习计划'), findsOneWidget);
    expect(find.text('运动计划'), findsOneWidget);
    expect(find.text('历史计划'), findsNWidgets(2));
    expect(find.text('有效的运动计划'), findsOneWidget);
    expect(find.text('已暂停的运动计划'), findsNothing,
        reason: '暂停的运动计划只能在历史里看');
    expect(find.text('今天没有需要执行的计划'), findsNothing,
        reason: '两区都有有效计划，不该出现空态');

    await tester.tap(find.text('历史计划').last);
    await tester.pumpAndSettle();
    expect(find.text('已结束的计划'), findsOneWidget);
    expect(find.text('已暂停的运动计划'), findsOneWidget);
  });

  testWidgets('只有运动区空时：同一句话只出现一次', (tester) async {
    Get.put(StudentController(aiCheckDelay: Duration.zero));
    await pumpBoost(tester, configure: (student) {
      student.studyPlans.assignAll([
        study('s1', '进行中的学习计划', StudyPlanStatus.active, past: true),
      ]);
      student.workoutPlans.assignAll([
        workout('w2', '已暂停的运动计划', active: false),
      ]);
    });

    expect(find.text('进行中的学习计划'), findsOneWidget);
    expect(find.text('今天没有需要执行的计划'), findsOneWidget,
        reason: '只有运动区空，空态来自运动区');
    expect(find.text('已暂停的运动计划'), findsNothing);
  });
}
