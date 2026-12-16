import 'dart:io';

import 'package:easy_learn_app/constants/teacher_tab.dart';
import 'package:easy_learn_app/controllers/classroom_controller.dart';
import 'package:easy_learn_app/pages/teacher/teacher_home_page.dart';
import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/http_classroom_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 老师端「真值 + 常驻班级条」判据。
///
/// 老师端刻意不复用家长骨架（他没有可见学生），所以这里不盯 5→4，
/// 盯的是五页由一份枚举生成、班级上下文五页共用、切班真的重拉数据。
///
/// 2026-12-16：老师端补上底栏第五页「我的」，常驻班级条退回纯班级上下文。
class _CountingApi extends DataApiClient {
  _CountingApi() : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  final List<String> calls = <String>[];

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async {
    calls.add('$path|$query');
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
            {
              'id': 'c2',
              'name': '三年级三班',
              'code': 'CS0303',
              'ownerUserId': 't1',
              'memberCount': 1,
              'roleInClass': 'teacher',
            },
          ],
        };
      case '/data/classroom/members':
      case '/data/classroom/teacher':
      case '/data/classroom/students/pending':
      case '/data/classroom/announcement':
        return {'items': <dynamic>[]};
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

  String read(String path) => File(path).readAsStringSync();

  Future<_CountingApi> pumpPhone(WidgetTester tester) async {
    final api = _CountingApi();
    Get.put(
      ClassroomController(
        repository: HttpClassroomRepository(api),
      ),
    );
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const GetMaterialApp(home: TeacherHomePage()));
    await tester.pumpAndSettle();
    return api;
  }

  group('五页单一真值', () {
    test('底栏与切页都由 TeacherTab 生成，页面里不留裸下标', () {
      final src = read('lib/pages/teacher/teacher_home_page.dart');
      expect(
        TeacherTab.values.map((t) => t.label).toList(),
        ['班级', '作业检查', '公告', '花名册', '我的'],
        reason: '五页的名字只在枚举里定义一次',
      );
      expect(src, contains('for (final tab in TeacherTab.values)'));
      expect(src, isNot(contains('_tabIndex')), reason: '裸下标会与枚举漂移');
      // 「我的」与班级无关，切过去不该按班拉数。不写死整条表达式：
      // 只要两个条件都还在，日后怎么加括号都不该在这里红。
      expect(src, contains('tab != TeacherTab.classroom'));
      expect(src, contains('tab != TeacherTab.me'),
          reason: '切到「我的」还按班拉数 = 白跑一次网络');
    });

    test('不丢功能：五页各自的构建函数仍在，并都挂在枚举分支上', () {
      final src = read('lib/pages/teacher/teacher_home_page.dart');
      for (final page in [
        '_buildClassPage()',
        '_buildCheckPage()',
        '_buildNoticePage()',
        '_buildRosterPage()',
        'TeacherMeTab()',
      ]) {
        expect(src, contains(page), reason: '$page 被删 = 静默丢一个老师菜单');
      }
      for (final tab in TeacherTab.values) {
        expect(src, contains('TeacherTab.${tab.name} =>'),
            reason: '${tab.label} 没有对应分支，点了会没反应');
      }
      // 入口只在「我的」tab 一处：班级条上那两个 tooltip 必须撤净，
      // 否则同一个功能有两个落点，改一处忘一处。
      final bar = read('lib/pages/teacher/widgets/teacher_context_bar.dart');
      expect(bar, isNot(contains("tooltip: '使用帮助'")),
          reason: '帮助入口已迁进「我的」tab，班级条上不该再挂一份');
      expect(bar, isNot(contains("tooltip: '个人信息'")));
      expect(bar, isNot(contains("Get.toNamed('/profile'")));
    });
  });

  group('常驻班级上下文条', () {
    testWidgets('显示当前班 / 班主任 / 班级号 / 人数，切五页都不消失',
        (tester) async {
      await pumpPhone(tester);
      Text nameOf() =>
          tester.widget<Text>(find.byKey(const Key('teacher-context-name')));

      expect(nameOf().data, '三年级二班');
      expect(
        tester.widget<Text>(find.byKey(const Key('teacher-context-meta'))).data,
        contains('班主任 · 班级号 CS0302 · 3 名学生'),
      );

      // 五页共用一份上下文：切任何一页（含新增的「我的」），条都还在且还是这个班。
      for (final tab in TeacherTab.values) {
        await tester.tap(find.byIcon(tab.icon));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('teacher-context-name')), findsOneWidget,
            reason: '${tab.label} 页把常驻班级条弄丢了');
        expect(nameOf().data, '三年级二班');
      }
    });

    testWidgets('切班走 _openSelected：常驻条换班，成员/公告/进度一起重拉',
        (tester) async {
      final api = await pumpPhone(tester);
      final beforeMembers =
          api.calls.where((c) => c.startsWith('/data/classroom/members')).length;
      final beforeNotice = api.calls
          .where((c) => c.startsWith('/data/classroom/announcement'))
          .length;

      await tester.tap(find.byKey(const Key('teacher-context-switch')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(PopupMenuItem<String>),
          matching: find.text('三年级三班'),
        ),
      );
      await tester.pumpAndSettle();

      final name =
          tester.widget<Text>(find.byKey(const Key('teacher-context-name')));
      expect(name.data, '三年级三班', reason: '下拉选了新班，条还写旧班 = 点了没反应');
      expect(
        tester.widget<Text>(find.byKey(const Key('teacher-context-meta'))).data,
        contains('任课老师 · 班级号 CS0303 · 1 名学生'),
      );
      expect(
        api.calls.where((c) => c.startsWith('/data/classroom/members')).length,
        greaterThan(beforeMembers),
        reason: '切班只换文字不重拉成员，就是装出来的上下文',
      );
      expect(
        api.calls
            .where((c) => c.startsWith('/data/classroom/announcement'))
            .length,
        greaterThan(beforeNotice),
        reason: '切班必须连公告一起换，否则看到的是上一个班的内容',
      );
    });

    testWidgets('无班级时安静降级：常驻条给空态，不抛错', (tester) async {
      Get.put(
        ClassroomController(
          repository: HttpClassroomRepository(_EmptyApi()),
        ),
      );
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const GetMaterialApp(home: TeacherHomePage()));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('teacher-context-name')), findsOneWidget);
      expect(find.byKey(const Key('teacher-context-switch')), findsNothing);
    });
  });
}

/// 没有任何班的老师：常驻条只能说「尚未选择班级」，不能报错。
class _EmptyApi extends DataApiClient {
  _EmptyApi() : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async =>
      {'items': <dynamic>[]};
}
