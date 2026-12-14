import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/design/tokens.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/parent/parent_home_page.dart';
import 'package:easy_learn_app/pages/parent/widgets/child_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 家长首页「选择孩子」的两个入口合成一个。
///
/// ## 真机反馈（2026-12-03）
///
/// > 当家长和多个孩子结伴时，这首页，有个选择孩子的方框，这个可以去掉了，
/// > 这上头已经有个下拉框可以选择孩子就行。但是这个输入框风格要调整，
/// > 变小变精致，字体也要和刚刚截图里的那个粗体小字体一样即可。
///
/// 所以这一组盯三件事，缺一条都会退化成「看着改过了，其实没改对」：
///   ① 正文里那张卡**真的不在了**（不是被藏起来）；
///   ② 顶栏下拉还在，而且**比原来小**（原来 17 号、约 40dp 高）；
///   ③ 点得动 —— 切换孩子仍然是它唯一的作用，改样式最容易把它改坏。
///
/// ⚠️ 断言必须打在**渲染出来的字**上：把字号改小的同时把名字缩没，
/// 「控件还在」这条断言照样绿 —— 而家长会看不到现在看的是哪个孩子。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(() {
    Get.closeAllSnackbars();
    Get.reset();
  });

  UserModel parentUser() => UserModel(
    id: 'p_1',
    name: '李鹏',
    phone: '18684960521',
    role: 'parent',
    avatar: '👨',
  );

  /// 只摘掉 `loadData`（它会连库拉一整套家长端数据），其余照常。
  Future<ParentController> pumpHome(WidgetTester tester) async {
    Get.put(AuthController()).currentUser.value = parentUser();
    // ⚠️ 必须显式写 `Get.put<ParentController>(...)`：不写的话 GetX 按
    // **静态类型**（`_QuietParentController`）注册，页面里的
    // `Get.put(ParentController())` 会另建一个空实例，下拉根本不出现。
    final parent = Get.put<ParentController>(_QuietParentController());
    parent.boundStudents.assignAll(const [
      ParentChild(id: 's_1', name: '林小宇'),
      ParentChild(id: 's_2', name: '林小桐'),
    ]);
    parent.selectedStudentId.value = 's_1';

    await tester.pumpWidget(const GetMaterialApp(home: ParentHomePage()));
    await tester.pump();
    return parent;
  }

  testWidgets('正文不再有「选择孩子」方框，顶栏下拉是唯一入口', (tester) async {
    await pumpHome(tester);

    expect(
      find.text('选择孩子'),
      findsNothing,
      reason: '首页正文的卡片已撤掉；顶栏下拉就是选孩子的地方',
    );
    expect(find.byType(ChildSelectorCard), findsNothing);
    expect(find.byType(ChildSelectorDropdown), findsOneWidget);
  });

  testWidgets('下拉变小变精致：13 号粗体、整体不高于 40dp', (tester) async {
    await pumpHome(tester);

    final size = tester.getSize(find.byType(ChildSelectorDropdown));
    expect(
      size.height,
      lessThan(30),
      reason: '原来是主色胶囊 + 17 号字（约 40dp 高），现在要是薄薄一条',
    );

    final name = tester.widget<Text>(
      find.descendant(
        of: find.byType(ChildSelectorDropdown),
        matching: find.text('林小宇'),
      ),
    );
    expect(name.style?.fontSize, AppType.bodySize,
        reason: '字阶收敛后与「计划」页同类小字共用 body 档，不再各写 13/14');
    expect(name.style?.fontWeight, FontWeight.w700);
  });

  testWidgets('点下拉能切换孩子（样子变了，功能不能丢）', (tester) async {
    final parent = await pumpHome(tester);
    expect(parent.selectedStudentId.value, 's_1');

    await tester.tap(find.byType(ChildSelectorDropdown));
    await tester.pumpAndSettle();
    await tester.tap(find.text('林小桐').last);
    await tester.pumpAndSettle();

    expect(
      parent.selectedStudentId.value,
      's_2',
      reason: '下拉改小之后如果点不动，家长就只能看一个孩子',
    );
  });
}

class _QuietParentController extends ParentController {
  @override
  Future<void> loadData() async {
    // 刻意不拉数据（连库）。父类构造与 onInit 的其余部分照常。
  }
}
