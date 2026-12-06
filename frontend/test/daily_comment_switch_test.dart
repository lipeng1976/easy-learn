import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/pages/shared/daily_comment_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 每日点评：换点评对象必须清空草稿（2026-12-06）。
///
/// 这一页顶部有独立的 ChildSelectorCard，家长也可能在别的页顶栏切孩子 ——
/// 两者改的是同一个 selectedStudentId。不清的话，给老大写好的评语在切到
/// 老二后原样发出去，而页面上写着「点评对象：老二」，看不出任何破绽。
///
/// 判据打在**输入框里的真实文本**上，不是「页面重建了」——重建但草稿还在
/// 正是这个 bug 的样子。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(() {
    Get.closeAllSnackbars();
    Get.reset();
  });

  Future<ParentController> pumpPage(WidgetTester tester) async {
    // 这个页面有一屏的点评表单，默认 768×512 测试视口会差 1px 溢出 ——
    // 那是测试视口问题，不是页面 bug；给够高度让断言跑在布局之外。
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final parent = Get.put<ParentController>(_QuietParentController());
    parent.boundStudents.assignAll(const [
      ParentChild(id: 'stu_1', name: '老大'),
      ParentChild(id: 'stu_2', name: '老二'),
    ]);
    parent.selectedStudentId.value = 'stu_1';
    await tester.pumpWidget(const GetMaterialApp(home: DailyCommentPage()));
    await tester.pump();
    return parent;
  }

  TextField fieldOf(WidgetTester tester, String label) => tester.widget<TextField>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(TextField),
        ),
      );

  testWidgets('切孩子：整段草稿被重置，不会发到另一个孩子名下', (tester) async {
    final parent = await pumpPage(tester);
    final content = fieldOf(tester, '点评内容');
    expect(content.controller!.text, contains('专注度不错'), reason: '前置：默认文案');

    content.controller!.text = '专门写给老大的评语，老二不该看到';
    await tester.pump();

    parent.selectedStudentId.value = 'stu_2';
    await tester.pump();

    final after = fieldOf(tester, '点评内容');
    expect(
      after.controller!.text,
      '今天专注度不错，作业完成质量也稳定，继续保持。',
      reason: '切换对象后必须回到默认草稿，否则一按发布就串到老二名下',
    );
    // 确认切换真的发生，不是断言空转。
    expect(parent.selectedStudentId.value, 'stu_2');
  });

  testWidgets('评级也跟着重置，不是只清正文', (tester) async {
    final parent = await pumpPage(tester);
    // 快捷评级用的是 ChoiceChip，点「待改进」改掉默认评级。
    await tester.tap(find.text('待改进'));
    await tester.pump();
    final selectedBefore = tester.widget<ChoiceChip>(
      find.ancestor(
        of: find.text('待改进'),
        matching: find.byType(ChoiceChip),
      ),
    );
    expect(selectedBefore.selected, isTrue, reason: '前置：评级已改');

    parent.selectedStudentId.value = 'stu_2';
    await tester.pump();

    final selectedAfter = tester.widget<ChoiceChip>(
      find.ancestor(
        of: find.text('待改进'),
        matching: find.byType(ChoiceChip),
      ),
    );
    expect(
      selectedAfter.selected,
      isFalse,
      reason: '评级控制器重置回「非常优秀」，待改进不该还亮着',
    );
    final defaultChip = tester.widget<ChoiceChip>(
      find.ancestor(
        of: find.text('非常优秀'),
        matching: find.byType(ChoiceChip),
      ),
    );
    expect(defaultChip.selected, isTrue);
  });
}

class _QuietParentController extends ParentController {
  @override
  Future<void> loadData() async {}
}
