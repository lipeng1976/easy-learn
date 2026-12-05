import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/services/default_child.dart';
import 'package:easy_learn_app/widgets/default_child_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 默认孩子：设定一次，每次进家长端先看他；顶栏切换只看本次。
///
/// 这组判据盯三件事，缺一条都会退化回「每次都从第一个孩子开始」或
/// 「看一眼老二就把默认改成老二」：
///   ① 冷启动选中 = 设定的默认（不是 bound.first）；
///   ② 默认孩子被解绑 → 回退第一个，但设置本身不清；
///   ③ 切换选中不写设置；只有显式 setDefaultStudent 才写。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  String? stored;
  int writes = 0;

  setUp(() {
    stored = null;
    writes = 0;
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'p_1',
      name: '家长',
      phone: '18684960521',
      role: 'parent',
      avatar: '',
    );
  });

  tearDown(() {
    Get.closeAllSnackbars();
    Get.reset();
  });

  /// 假读写：只认当前账号 p_1。用它证明「写的是默认、不是选中」。
  ParentController makeController({List<ParentChild>? children}) {
    final c = ParentController(
      readDefaultChild: (_) async => stored,
      writeDefaultChild: (_, id) async {
        writes += 1;
        stored = id;
      },
    );
    c.boundStudents.assignAll(children ?? const [
      ParentChild(id: 's_1', name: '老大'),
      ParentChild(id: 's_2', name: '老二'),
    ]);
    return c;
  }

  test('key 按家长账号隔离，两个账号不串', () {
    expect(DefaultChildSettings.keyFor('p_1'), 'parent.defaultStudent.p_1');
    expect(DefaultChildSettings.keyFor('p_2'), 'parent.defaultStudent.p_2');
    expect(
      DefaultChildSettings.keyFor('p_1') == DefaultChildSettings.keyFor('p_2'),
      isFalse,
    );
  });

  test('冷启动选中默认孩子，不是列表第一个', () async {
    stored = 's_2';
    final c = makeController();
    await c.applyDefaultChild('p_1');

    expect(
      c.selectedStudentId.value,
      's_2',
      reason: '设了老二为默认，进来就该看老二，即使老大排在前面',
    );
    expect(c.defaultStudentId.value, 's_2');
  });

  test('没设默认时仍用第一个孩子（旧行为不退化）', () async {
    final c = makeController();
    await c.applyDefaultChild('p_1');

    expect(c.selectedStudentId.value, 's_1');
    expect(c.defaultStudentId.value, '');
  });

  test('默认孩子被解绑 → 回退第一个；设置保留，重结伴后仍生效', () async {
    stored = 's_2';
    final c = makeController();
    // 模拟解绑老二后重新加载：只剩老大
    c.boundStudents.assignAll(const [ParentChild(id: 's_1', name: '老大')]);
    await c.applyDefaultChild('p_1');

    expect(c.selectedStudentId.value, 's_1', reason: '默认孩子不在列表里要回退');
    expect(c.defaultStudentId.value, '', reason: '界面显示「未设置」');
    expect(stored, 's_2', reason: '不能删设置：重新结伴后默认仍该生效');

    // 老二回来了；模拟下次冷启动（选中清空），默认重新生效
    c.boundStudents.assignAll(const [
      ParentChild(id: 's_1', name: '老大'),
      ParentChild(id: 's_2', name: '老二'),
    ]);
    c.selectedStudentId.value = '';
    await c.applyDefaultChild('p_1');
    expect(c.selectedStudentId.value, 's_2');
  });

  test('顶栏切换只改选中，不写默认', () async {
    stored = 's_1';
    final c = makeController();
    await c.applyDefaultChild('p_1');

    c.selectedStudentId.value = 's_2'; // 家长在首页下拉切到老二
    expect(writes, 0, reason: '切换查看不是设默认，绝不能落盘');
    expect(stored, 's_1');
    expect(c.defaultStudentId.value, 's_1');
  });

  test('显式设置默认才写盘，且不动当前查看的孩子', () async {
    final c = makeController();
    await c.applyDefaultChild('p_1');
    c.selectedStudentId.value = 's_1'; // 正在看老大

    await c.setDefaultStudent('s_2');

    expect(writes, 1);
    expect(stored, 's_2');
    expect(c.defaultStudentId.value, 's_2');
    expect(
      c.selectedStudentId.value,
      's_1',
      reason: '设默认不该把家长从当前页面弹走',
    );
  });

  testWidgets('多孩才显示设置卡；点未选中项写入默认', (tester) async {
    stored = 's_1';
    final c = makeController();
    await c.applyDefaultChild('p_1');

    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: Obx(() => DefaultChildCard(
          students: c.boundStudents.toList(),
          defaultId: c.defaultStudentId.value,
          onSetDefault: c.setDefaultStudent,
        )),
      ),
    ));
    await tester.pump();

    expect(find.text('默认孩子'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget, reason: '只有一个默认带星标');

    await tester.tap(find.widgetWithText(ChoiceChip, '老二'));
    await tester.pumpAndSettle();

    expect(stored, 's_2');
    expect(c.defaultStudentId.value, 's_2');
    // 设完仍停留在原来查看的孩子（冷启动选中 s_1，不因设默认而跳走）
    expect(c.selectedStudentId.value, 's_1');
  });

  testWidgets('单孩不显示设置卡', (tester) async {
    final c = makeController(children: const [ParentChild(id: 's_1', name: '老大')]);
    await c.applyDefaultChild('p_1');

    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(body: DefaultChildCard(
        students: c.boundStudents,
        defaultId: c.defaultStudentId.value,
        onSetDefault: c.setDefaultStudent,
      )),
    ));
    expect(find.text('默认孩子'), findsNothing);
  });
}
