import 'package:easy_learn_app/controllers/ai_observe_controller.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/pages/parent/ai_observe_page.dart';
import 'package:easy_learn_app/repositories/review_repository.dart';
import 'package:easy_learn_app/services/ai_config.dart';
import 'package:easy_learn_app/services/judgement_ab.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 运行观察页默认看哪个孩子（2026-12-06）。
///
/// 结伴列表的 first 按名字/结伴时间排，跟家长设的默认孩子、顶栏当前选中的
/// 孩子都不是一回事。原来页面 initState 写死 `bound.first.id`，于是
/// 「设了默认看老二、进运行观察看到的还是老大」——不报错，只是安静看错人。
///
/// 判据必须打在 **controller 最终选中的 id** 上，而不是「下拉渲染了几项」：
/// 下拉有老二不代表默认观察的就是老二。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(() {
    Get.reset();
  });

  Future<AiObserveController> pumpPageWith(
    WidgetTester tester, {
    required String selected,
  }) async {
    final parent = Get.put<ParentController>(_QuietParentController());
    parent.boundStudents.assignAll(const [
      ParentChild(id: 'stu_1', name: '老大'),
      ParentChild(id: 'stu_2', name: '老二'),
    ]);
    parent.selectedStudentId.value = selected;

    final controller = AiObserveController(
      config: const AiConfig(),
      identity: const AiIdentity(studentId: 'par_1'),
      review: _SilentReview(),
    );
    await tester.pumpWidget(
      GetMaterialApp(home: AiObservePage(controller: controller)),
    );
    await tester.pump();
    return controller;
  }

  testWidgets('默认观察当前选中的孩子，不是列表第一个', (tester) async {
    final controller = await pumpPageWith(tester, selected: 'stu_2');
    expect(
      controller.studentId.value,
      'stu_2',
      reason: '设默认/顶栏选中老二后，一致率必须按老二算；first 是另一个孩子',
    );
  });

  testWidgets('选中态还没到（空）时回退 first，不让页面空着', (tester) async {
    final controller = await pumpPageWith(tester, selected: '');
    expect(
      controller.studentId.value,
      'stu_1',
      reason: 'loadData 异步，孩子先到而选中还没写时仍要有观察对象',
    );
  });

  testWidgets('选中的 id 不在结伴列表（刚解绑）时回退 first', (tester) async {
    final controller = await pumpPageWith(tester, selected: 'stu_gone');
    expect(controller.studentId.value, 'stu_1');
  });
}

/// 不拉家长数据，只保留 boundStudents / selectedStudentId 两个状态。
class _QuietParentController extends ParentController {
  @override
  Future<void> loadData() async {}
}

/// 一致率查询静默返回空：页面只读这个数，测试不关心它的值。
class _SilentReview implements ReviewRepository {
  @override
  Future<List<JudgementABRecord>> queryJudgementAB({
    String? studentId,
    String? mistakeId,
  }) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
