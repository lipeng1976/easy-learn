import 'dart:io';

import 'package:easy_learn_app/controllers/auth_controller.dart';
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

    test('运动入口与计划卡都在页底', () {
      final src = codeOnly(read('lib/pages/student/tabs/plan_tab.dart'));
      final plansAt = src.indexOf('...plans.map(');
      final workoutAt = src.indexOf('const WorkoutEntryCard()');
      final bannerAt = src.indexOf('_TodayCheckinBanner(controller: controller)');
      expect(plansAt, greaterThan(0));
      expect(
        workoutAt,
        greaterThan(plansAt),
        reason: '运动卡要在计划卡之后，不能再占首屏',
      );
      expect(bannerAt, lessThan(workoutAt));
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

  Future<void> pumpBoost(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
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
  }

  testWidgets('提升页：有效计划显示，已结束的不在主页，空框不再出现', (tester) async {
    final student = Get.put(StudentController(aiCheckDelay: Duration.zero));
    student.studyPlans.assignAll([
      study('s1', '进行中的学习计划', StudyPlanStatus.active, past: true),
      study('s2', '已完成的学习计划', StudyPlanStatus.completed, past: true),
    ]);
    await pumpBoost(tester);

    expect(find.text('进行中的学习计划'), findsOneWidget);
    expect(find.text('已完成的学习计划'), findsNothing,
        reason: '已结束的计划只能从历史入口进');
    expect(find.text('今天没有需要执行的学习计划'), findsNothing,
        reason: '页顶空框必须消失');
  });

  testWidgets('空计划时说「今天没有需要执行的计划」，点历史能进归档', (tester) async {
    final student = Get.put(StudentController(aiCheckDelay: Duration.zero));
    student.studyPlans.assignAll([
      study('s2', '已完成的学习计划', StudyPlanStatus.completed, past: true),
    ]);
    await pumpBoost(tester);

    expect(find.text('今天没有需要执行的计划'), findsOneWidget);
    expect(find.text('今天没有需要执行的学习计划'), findsNothing);

    await tester.tap(find.text('历史计划').first);
    await tester.pumpAndSettle();
    expect(find.text('已结束的计划'), findsOneWidget);
    expect(find.text('已完成的学习计划'), findsOneWidget);
  });
}
