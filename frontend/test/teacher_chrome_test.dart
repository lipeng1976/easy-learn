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
/// 撤顶栏不是删功能：正文必须自己套 SafeArea，否则内容钻到状态栏下面。
/// 判据盯四件事：
///   ① 老师首页没有 AppBar，也没有残留的顶栏按钮；
///   ② 班级条贴着屏幕顶（dy=0），不再有 56dp 的标题行把它顶下去；
///   ③ 2026-12-16：帮助 / 个人信息已从班级条迁进底栏第五页「我的」，
///      班级条退回纯班级上下文 —— 切五页都不该丢条，也不该再出现那两个入口；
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
          reason: '个人信息入口只在「我的」tab，首页不再重复');
      expect(home.contains("Get.toNamed('/help')"), isFalse,
          reason: '帮助入口只在「我的」tab，首页不再重复');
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

  group('② 顶栏两个入口迁进「我的」tab', () {
    test('班级条只剩班级上下文，两个入口都迁走了', () {
      final bar = codeOnly(read('lib/pages/teacher/widgets/teacher_context_bar.dart'));
      expect(bar.contains("tooltip: '使用帮助'"), isFalse);
      expect(bar.contains("tooltip: '个人信息'"), isFalse);
      expect(bar.contains("Get.toNamed('/help')"), isFalse);
      expect(bar.contains("Get.toNamed('/profile')"), isFalse,
          reason: '班级条再挂一份个人信息入口，改一处就会忘另一处');
      // 切班下拉是班级上下文本身，不能被「撤入口」连带撤掉。
      expect(bar.contains("key: const Key('teacher-context-switch')"), isTrue);
    });

    testWidgets('真跑：班级条上不再有这两个入口，但切班下拉还在', (tester) async {
      await pumpTeacher(tester);
      for (final tooltip in ['使用帮助', '个人信息']) {
        expect(find.byTooltip(tooltip), findsNothing,
            reason: '$tooltip 还在班级条上 = 入口没迁干净');
      }
      expect(find.byKey(const Key('teacher-context-switch')), findsOneWidget);
    });
  });

  group('③ 800×600 下班级条不溢出', () {
    testWidgets('真跑：班级条保持设计高度，五页切换不丢', (tester) async {
      await pumpTeacher(tester, size: const Size(800, 600));
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(TeacherContextBar)).height,
        TeacherContextBar.barHeight,
      );
      // 五页逐个走一遍：新增「我的」这一页最容易出的错就是把常驻条弄丢
      // （它的 body 是 Expanded 里的第二个孩子，不是页面自带的）。
      for (final icon in [
        Icons.fact_check_outlined,
        Icons.campaign_outlined,
        Icons.people_outline,
        Icons.person_outline,
      ]) {
        await tester.tap(find.byIcon(icon));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(TeacherContextBar), findsOneWidget);
        expect(find.byTooltip('切换班级'), findsOneWidget);
      }
    });
  });
}
