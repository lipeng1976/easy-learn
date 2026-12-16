import 'dart:io';

import 'package:easy_learn_app/constants/teacher_tab.dart';
import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/teacher/tabs/teacher_me_tab.dart';
import 'package:easy_learn_app/controllers/classroom_controller.dart';
import 'package:easy_learn_app/pages/teacher/teacher_home_page.dart';
import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/http_classroom_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 2026-12-16 老师端「我的」tab 的判据。
///
/// 「底栏多了一页」本身证明不了什么 —— 把两项入口删了也还剩一个空页。
/// 所以这里钉住会静默出错的三件事：
///   ① 原班级条上的「个人信息 / 使用帮助」两项一个不少地落到这一页，
///      且各自有明确路由落点（丢了入口比丢功能更隐蔽：页在、按钮没了）；
///   ② 底栏第五个是「我的」，名字与图标只在枚举里定义一次；
///   ③ 入口行只从公共 `MeEntryTile` 出，与学生端 / 家长端不再各画一套。
///
/// 身份卡另有一条：老师没有年级，能说的是 `UserModel.subject`（任教学科）；
/// 没填时必须如实说「未设置」，不能拿占位词冒充「已设置」。
String read(String path) => File(path).readAsStringSync();

UserModel teacherUser({String subject = ''}) => UserModel(
      id: 't1',
      name: '张三',
      phone: '13800000001',
      role: 'teacher',
      avatar: '👩‍🏫',
      subject: subject,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(Get.reset);

  group('老师端「我的」tab：两项入口全部落地', () {
    test('两项入口的路由落点齐全，一个不丢', () {
      final src = read('lib/pages/teacher/tabs/teacher_me_tab.dart');
      for (final entry in [
        "onTapTo: '/profile'",
        "onTapTo: '/help'",
      ]) {
        expect(src.contains(entry), isTrue,
            reason: '$entry 丢了 —— 撤掉班级条按钮后这一项就没地方进了');
      }
      for (final label in ['个人信息', '使用帮助']) {
        expect(src.contains("title: '$label'"), isTrue,
            reason: '$label 不在老师端「我的」tab 里');
      }
    });

    test('底栏第五个是「我的」，名字与图标只在枚举里定义一次', () {
      expect(TeacherTab.values.length, 5);
      expect(TeacherTab.values.last, TeacherTab.me);
      expect(TeacherTab.me.label, '我的');
      expect(TeacherTab.me.icon, Icons.person_outline);
      // 入口只在「我的」tab 一处：班级条不再挂第二份。
      final bar = read('lib/pages/teacher/widgets/teacher_context_bar.dart');
      final codeOnly = bar
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(codeOnly.contains("Get.toNamed('/profile'"), isFalse);
      expect(codeOnly.contains("Get.toNamed('/help'"), isFalse);
      expect(codeOnly.contains('PopupMenuButton'), isTrue,
          reason: '切班下拉还在 —— 这条只撤功能入口，不撤班级上下文');
    });

    test('入口行只有一份公共 widget，学生 / 家长 / 老师都从它出', () {
      final tile = read('lib/widgets/me_entry_tile.dart');
      expect(tile.contains('class MeEntryTile'), isTrue);
      for (final path in [
        'lib/pages/student/tabs/me_tab.dart',
        'lib/pages/parent/tabs/parent_me_tab.dart',
        'lib/pages/teacher/tabs/teacher_me_tab.dart',
      ]) {
        expect(read(path).contains('me_entry_tile.dart'), isTrue,
            reason: '$path 必须共用同一份入口行，不能各画一套');
      }
    });
  });

  group('身份卡说真话', () {
    testWidgets('填了任教学科就写「任教学科 X」', (tester) async {
      Get.put(AuthController(initialUser: teacherUser(subject: '数学')));
      await tester.pumpWidget(
        GetMaterialApp(home: Scaffold(body: TeacherMeTab())),
      );
      await tester.pumpAndSettle();

      expect(find.text('任教学科 数学'), findsOneWidget);
      expect(find.textContaining('未设置'), findsNothing,
          reason: '明明填了还写未设置 = 身份卡在骗人');
      expect(find.text('张三'), findsOneWidget);
    });

    testWidgets('没填任教学科时如实写「未设置」，不拿占位词冒充', (tester) async {
      Get.put(AuthController(initialUser: teacherUser()));
      await tester.pumpWidget(
        GetMaterialApp(home: Scaffold(body: TeacherMeTab())),
      );
      await tester.pumpAndSettle();

      expect(find.text('任教学科未设置'), findsOneWidget);
      expect(find.text('任教学科 '), findsNothing);
    });

    testWidgets('没注册 AuthController 也不崩，两个入口照常在', (tester) async {
      // 判据里常有人只挂这一页不装登录态。那时不能包 Obx ——
      // builder 里没有响应式变量，GetX 会抛「improper use of Obx」，
      // 表现是整页 build 被打断、两个入口全都不见（静默失败）。
      expect(Get.isRegistered<AuthController>(), isFalse);
      await tester.pumpWidget(
        GetMaterialApp(home: Scaffold(body: TeacherMeTab())),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('个人信息'), findsOneWidget);
      expect(find.text('使用帮助'), findsOneWidget);
    });
  });

  group('接进老师首页', () {
    test('底栏第五项点得开，且打开的就是这一页', () {
      final src = read('lib/pages/teacher/teacher_home_page.dart');
      expect(src.contains('TeacherTab.me => const TeacherMeTab()'), isTrue,
          reason: '枚举里有「我的」而 _buildTab 没分支 = 点了没反应');
      expect(src.contains("import 'tabs/teacher_me_tab.dart'"), isTrue);
    });

    testWidgets('真跑：点底栏「我的」进得来、班级条还在、两个入口在', (tester) async {
      Get.put(AuthController(initialUser: teacherUser(subject: '数学')));
      Get.put(
        ClassroomController(
          repository: HttpClassroomRepository(_OneClassApi()),
        ),
      );
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(home: const TeacherHomePage()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 默认落在「班级」页：此时两个入口不该在（它们在第五页）。
      expect(find.text('个人信息'), findsNothing);

      await tester.tap(find.byIcon(TeacherTab.me.icon));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull,
          reason: '切到「我的」页抛异常 = 这一页根本没建起来');
      expect(find.text('个人信息'), findsOneWidget);
      expect(find.text('使用帮助'), findsOneWidget);
      expect(find.text('任教学科 数学'), findsOneWidget);
      // 班级条是 body 的常驻行，不因切页而消失。
      expect(find.byKey(const Key('teacher-context-name')), findsOneWidget);
    });
  });

  testWidgets('两项入口都渲染出来，点了分别进对应页', (tester) async {
    Get.put(AuthController(initialUser: teacherUser(subject: '语文')));
    const routes = <String, String>{
      '/help': '帮助页占位',
      '/profile': '资料页占位',
    };
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(body: TeacherMeTab()),
      getPages: <GetPage>[
        for (final route in routes.entries)
          GetPage(
            name: route.key,
            page: () => Scaffold(
              appBar: AppBar(title: Text(route.value)),
            ),
          ),
      ],
    ));
    await tester.pumpAndSettle();

    for (final label in ['个人信息', '使用帮助']) {
      expect(find.text(label), findsOneWidget, reason: '$label 应该看得到');
    }
    expect(find.byType(ListTile), findsNWidgets(2));

    // 用 icon 定位而不是文案：列表里本来就有一行「使用帮助」，
    // 用 find.text 点进去点的是列表行、判据又数一遍列表行，等于没判。
    // 占位页标题故意与入口文案不同名（「帮助页占位」），避免同名歧义。
    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pumpAndSettle();
    expect(find.text('帮助页占位'), findsOneWidget,
        reason: '帮助入口必须真的打开帮助页');

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();
    expect(find.text('资料页占位'), findsOneWidget,
        reason: '个人信息入口必须真的打开个人信息页');
  });
}

/// 只返回一个班的替身：够首页建起来就行，本判据不关心班级数据。
class _OneClassApi extends DataApiClient {
  _OneClassApi()
      : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async {
    if (path == '/data/classroom') {
      return {
        'items': [
          {
            'id': 'c1',
            'name': '三年级二班',
            'code': 'CS0302',
            'ownerUserId': 't1',
            'memberCount': 3,
            'roleInClass': 'head',
          },
        ],
      };
    }
    return {'items': <dynamic>[]};
  }
}
