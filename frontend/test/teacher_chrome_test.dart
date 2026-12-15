import 'dart:io';

import 'package:easy_learn_app/controllers/classroom_controller.dart';
import 'package:easy_learn_app/pages/teacher/teacher_home_page.dart';
import 'package:easy_learn_app/pages/teacher/widgets/teacher_context_bar.dart';
import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/http_classroom_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 2026-12-15 老师端顶栏整体撤掉后的判据。
///
/// 撤顶栏不是删功能：原顶栏的「使用帮助 / 个人信息」迁进常驻班级条，
/// 而且正文必须自己套 SafeArea，否则内容钻到状态栏下面。判据盯四件事：
///   ① 老师首页没有 AppBar，也没有残留的顶栏按钮；
///   ② 班级条贴着屏幕顶（dy=0），不再有 56dp 的标题行把它顶下去；
///   ③ 帮助 / 个人信息入口仍在班级条上，点了能进对应页；
///   ④ 800×600 下班级条不溢出。
String read(String path) => File(path).readAsStringSync();

String codeOnly(String src) => src
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

class _FakeApi extends DataApiClient {
  _FakeApi() : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async {
    switch (path) {
      case '/data/classroom':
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
      case '/data/classroom/progress':
        return {
          'day': '2026-12-14',
          'isHead': true,
          'scopeSubject': '',
          'items': <dynamic>[],
        };
    }
    return {'items': <dynamic>[]};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(Get.reset);

  Future<void> pumpTeacher(WidgetTester tester, {Size? size}) async {
    Get.put(
      ClassroomController(repository: HttpClassroomRepository(_FakeApi())),
    );
    tester.view.physicalSize = size ?? const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GetMaterialApp(
      home: const TeacherHomePage(),
      getPages: <GetPage>[
        GetPage(
          name: '/help',
          page: () => Scaffold(appBar: AppBar(title: const Text('使用帮助'))),
        ),
        GetPage(
          name: '/profile',
          page: () => Scaffold(appBar: AppBar(title: const Text('个人信息'))),
        ),
      ],
    ));
    await tester.pumpAndSettle();
  }

  group('① 老师首页顶栏已整个撤掉', () {
    test('没有 AppBar，正文自己套 SafeArea，首页不再重复个人信息入口', () {
      // 只盯首页骨架：作业明细页是二级页，需要 AppBar 的返回按钮，不算顶栏。
      final all = codeOnly(read('lib/pages/teacher/teacher_home_page.dart'));
      final home = all
          .split('class TeacherHomePage')
          .last
          .split('class _PlanPageHeader')
          .first;
      expect(home.contains('appBar:'), isFalse, reason: '老师端不该再留顶栏');
      expect(home.contains('AppBar('), isFalse, reason: '老师端不该再留顶栏');
      expect(home.contains("Get.toNamed('/profile')"), isFalse,
          reason: '个人信息入口只在常驻班级条，首页不再重复');
      expect(home.contains("Get.toNamed('/help')"), isFalse,
          reason: '帮助入口只在常驻班级条，首页不再重复');
      expect(home.contains('SafeArea('), isTrue,
          reason: '撤掉 AppBar 后正文不套 SafeArea 会钻到状态栏下面');
    });

    testWidgets('真跑：没有 AppBar 组件，班级条贴顶', (tester) async {
      await pumpTeacher(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(AppBar), findsNothing,
          reason: '首页真跑还挂着 AppBar = 顶栏没撤干净');
      expect(find.byType(TeacherContextBar), findsOneWidget);
      expect(tester.getTopLeft(find.byType(TeacherContextBar)).dy, 0,
          reason: '班级条不在顶部，说明还有标题行占着位置');
      expect(find.text('老师端'), findsNothing,
          reason: '标题行已撤，当前 tab 由底栏高亮表达');
    });
  });

  group('② 顶栏两个入口迁进常驻班级条', () {
    test('班级条源码里帮助与个人信息按钮都在', () {
      final bar = codeOnly(read('lib/pages/teacher/widgets/teacher_context_bar.dart'));
      expect(bar.contains("tooltip: '使用帮助'"), isTrue);
      expect(bar.contains("tooltip: '个人信息'"), isTrue,
          reason: '老师端没有「我的」tab，个人信息不能跟着顶栏一起消失');
      expect(bar.contains("Get.toNamed('/help')"), isTrue);
      expect(bar.contains("Get.toNamed('/profile')"), isTrue);
    });

    testWidgets('真跑：两个按钮是班级条的后代，点了分别进帮助页和个人信息页',
        (tester) async {
      await pumpTeacher(tester);
      for (final tooltip in ['使用帮助', '个人信息']) {
        expect(
          find.descendant(
            of: find.byType(TeacherContextBar),
            matching: find.byTooltip(tooltip),
          ),
          findsOneWidget,
          reason: '$tooltip 不在班级条里 = 撤顶栏后功能丢了',
        );
      }

      await tester.tap(find.byTooltip('使用帮助'));
      await tester.pumpAndSettle();
      expect(find.text('使用帮助'), findsOneWidget,
          reason: '帮助按钮必须真的打开帮助页');

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('个人信息'));
      await tester.pumpAndSettle();
      expect(find.text('个人信息'), findsOneWidget,
          reason: '个人信息按钮必须真的打开个人信息页');
    });
  });

  group('③ 800×600 下班级条不溢出', () {
    testWidgets('真跑：班级条保持设计高度，四页切换不丢', (tester) async {
      await pumpTeacher(tester, size: const Size(800, 600));
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(TeacherContextBar)).height,
        TeacherContextBar.barHeight,
      );
      for (final icon in [
        Icons.fact_check_outlined,
        Icons.campaign_outlined,
        Icons.people_outline,
      ]) {
        await tester.tap(find.byIcon(icon));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(TeacherContextBar), findsOneWidget);
        expect(find.byTooltip('使用帮助'), findsOneWidget);
        expect(find.byTooltip('个人信息'), findsOneWidget);
      }
    });
  });
}
