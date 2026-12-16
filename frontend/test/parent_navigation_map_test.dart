import 'dart:io';

import 'package:easy_learn_app/constants/parent_tab.dart';
import 'package:easy_learn_app/constants/student_tab.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/models/notification_model.dart';
import 'package:easy_learn_app/pages/parent/widgets/parent_app_bar.dart';
import 'package:easy_learn_app/pages/parent/widgets/parent_context_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 2026-12-14 家长端 5→4 + 常驻孩子上下文条的判据。
///
/// 「底栏只剩 4 个」本身证明不了什么——把心愿或积分删掉也是 4 个。
/// 所以这里钉住会静默出错的四件事：
///   ① 原两页组件仍在「激励」里被引用（功能没丢）；
///   ② 通知跳转走单一真值，心愿落在激励页的**心愿态**；
///   ③ 切孩子从顶栏移到了常驻条，而不是被删掉；
///   ④ 常驻条的「更新于」只读真实刷新时刻，绝不现场 `DateTime.now()`
///      把一份旧快照装成刚取的。
String read(String path) => File(path).readAsStringSync();

void main() {
  Get.testMode = true;

  group('家长端 5 tab 单一真值', () {
    test('顺序 / 标签 / 标题与规格一致', () {
      expect(ParentTab.values.map((t) => t.name).toList(), [
        'overview',
        'plans',
        'review',
        'incentive',
        'me',
      ]);
      expect(ParentTab.values.map((t) => t.label).toList(), [
        '概览',
        '提升',
        '复习',
        '激励',
        '我的',
      ]);
      expect(ParentTab.values.map((t) => t.title).toList(), [
        '孩子概览',
        '提升',
        '复习',
        '激励',
        '我的',
      ]);
    });

    test('12-16 改名：家长端与学生端第二个 tab 同名，页内大标题同步', () {
      expect(ParentTab.plans.label, StudentTab.boost.label,
          reason: '两端同一件事不该有两个名字（学生端叫「提升」）');
      final plans = read('lib/pages/parent/tabs/plans_tab.dart');
      expect(RegExp(r"const Text\(\s*'提升',").hasMatch(plans), isTrue,
          reason: '页内大标题仍写「计划」会让改名只改到一半');
      expect(RegExp(r"const Text\(\s*'计划',").hasMatch(plans), isFalse,
          reason: '页内大标题不该还留旧名');
    });

    test('通知类型落到 4 tab，心愿进激励页', () {
      expect(parentTabForNotification(NotificationType.wish), ParentTab.incentive);
      expect(parentTabForNotification(NotificationType.homework), ParentTab.overview);
      expect(parentTabForNotification(NotificationType.studyPlan), ParentTab.plans);
      expect(parentTabForNotification(NotificationType.review), ParentTab.review);
      for (final t in [
        NotificationType.dailyComment,
        NotificationType.relationship,
        NotificationType.system,
      ]) {
        expect(parentTabForNotification(t), isNull);
      }
    });
  });

  group('不遗失功能：旧两页与底栏', () {
    test('激励页仍引用原心愿 / 积分两个页面组件', () {
      final src = read('lib/pages/parent/tabs/incentive_tab.dart');
      expect(src.contains('const WishesParentTab()'), isTrue,
          reason: '心愿页不能丢，只能变成激励页里的一态');
      expect(src.contains('const PointsTab()'), isTrue,
          reason: '积分页不能丢，定价 / 奖励 / 扣分都还在里面');
      expect(src.contains('controller.incentivePanel.value'), isTrue,
          reason: '通知要能直接落到心愿态，状态不能在页面私有 setState 里');
    });

    test('首页 5 页与枚举同序，底栏由枚举生成', () {
      final src = read('lib/pages/parent/parent_home_page.dart');
      final body = src.substring(src.indexOf('final List<Widget> pages'));
      var last = -1;
      for (final n in [
        'OverviewTab()',
        'PlansTab()',
        'ReviewParentTab()',
        'IncentiveTab()',
        'ParentMeTab()',
      ]) {
        final i = body.indexOf(n);
        expect(i, greaterThan(last), reason: '$n 缺失或顺序不对');
        last = i;
      }
      expect(src.contains('for (final tab in ParentTab.values)'), isTrue,
          reason: '底栏标签不该再有第二份硬编码');
      expect(src.contains('label: \'心愿\''), isFalse);
      expect(src.contains('label: \'积分\''), isFalse);
    });

    test('通知页没有第二份家长端 tab 映射，心愿同时指定页内态', () {
      final codeOnly = read('lib/pages/shared/notifications_page.dart')
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(codeOnly.contains('parentTabForNotification(item.type)'), isTrue);
      expect(codeOnly.contains('_parentTabFor('), isFalse);
      expect(codeOnly.contains('parent.incentivePanel.value = IncentivePanel.wishes'),
          isTrue,
          reason: '只切到激励页却停在积分态，家长还是看不到兑换申请');
    });
  });

  group('常驻孩子上下文条', () {
    // 只看代码行：注释里提到「原来的下拉」不算代码。
    String codeOnly(String src) => src
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');

    test('顶栏压成单行：通知与切孩子并排在上下文条，个人信息图标撤掉', () {
      final bar = read('lib/pages/parent/widgets/parent_app_bar.dart');
      final context = read('lib/pages/parent/widgets/parent_context_bar.dart');
      final barCode = codeOnly(bar);
      final contextCode = codeOnly(context);
      // 2026-12-15：标题行撤掉，顶栏只剩一行 48dp 的上下文条。
      expect(barCode.contains('toolbarHeight: 0'), isTrue,
          reason: '标题行要压成 0，否则两行没有合并');
      expect(barCode.contains('bottom: PreferredSize('), isTrue);
      expect(barCode.contains('ParentContextBar('), isTrue);
      expect(barCode.contains('ChildSelectorDropdown('), isFalse,
          reason: '切孩子不该在组件外另起一行');
      expect(contextCode.contains('ChildSelectorDropdown('), isTrue,
          reason: '切孩子是全局真值，挪位置不等于删掉');
      // 个人信息已在第五个 tab「我的」，顶栏不再重复图标与跳转。
      expect(barCode.contains("tooltip: '个人信息'"), isFalse,
          reason: '个人信息入口在「我的」tab，顶栏不重复');
      expect(barCode.contains("Get.toNamed('/profile')"), isFalse,
          reason: '顶栏不该还有去个人信息的第二入口');
      expect(barCode.contains('PopupMenuButton'), isFalse,
          reason: '头像菜单五项已搬进「我的」tab，不该在顶栏再留一份');
      // 通知（伴学消息）从标题行下移到上下文条，与选孩子并排。
      expect(contextCode.contains("tooltip: '消息通知'"), isTrue,
          reason: '通知铃铛必须并在上下文条这一行');
      expect(barCode.contains("Get.toNamed('/notifications')"), isTrue,
          reason: '通知入口只是挪位置，跳转不能丢');
    });

    test('更新时间不现场取值：上下文条里没有 DateTime.now()', () {
      final src = codeOnly(read('lib/pages/parent/widgets/parent_context_bar.dart'));
      expect(src.contains('DateTime.now()'), isFalse,
          reason: '现场取当前时间会让旧快照看起来是刚取的');
      expect(src.contains('尚未更新'), isTrue,
          reason: '一次都没刷新过时必须如实说，不能编一个时间');
      final controller = codeOnly(
        read('lib/controllers/parent_controller.dart'),
      );
      expect(controller.contains('lastRefreshedAt.value = DateTime.now()'), isTrue,
          reason: '真值只能在 loadData 真正跑完时记一次');
    });

    Future<void> pumpBar(
      WidgetTester tester, {
      required List<ParentChild> children,
      DateTime? updatedAt,
    }) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        GetMaterialApp(
          home: Scaffold(
            appBar: ParentAppBar(
              students: children,
              selectedId: children.first.id,
              onSelect: (_) {},
              unreadCount: 0,
              lastUpdatedAt: updatedAt,
            ),
            body: const SizedBox(),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('没刷新过写「尚未更新」，刷新过才写真实时刻', (tester) async {
      await pumpBar(
        tester,
        children: const [ParentChild(id: 's1', name: '林小宇')],
      );
      expect(find.byType(ParentContextBar), findsOneWidget);
      expect(find.text('尚未更新'), findsOneWidget);

      await pumpBar(
        tester,
        children: const [ParentChild(id: 's1', name: '林小宇')],
        updatedAt: DateTime(2026, 12, 14, 14, 20),
      );
      expect(find.text('更新于 14:20'), findsOneWidget);
      expect(find.text('尚未更新'), findsNothing);
    });

    testWidgets('常驻条显示姓名与年级学期；没填就如实写未填', (tester) async {
      await pumpBar(
        tester,
        children: const [
          ParentChild(id: 's1', name: '林小宇', grade: '初一', term: '上'),
        ],
      );
      final name = tester.widget<Text>(find.byKey(const ValueKey('parent-context-name')));
      expect(name.data, '林小宇');
      expect(find.text('初一上学期'), findsOneWidget);

      await pumpBar(
        tester,
        children: const [ParentChild(id: 's1', name: '林小宇')],
      );
      expect(find.text('年级未填'), findsOneWidget,
          reason: '没填年级不能猜一个，更不能红条报错');
    });
  });
}
