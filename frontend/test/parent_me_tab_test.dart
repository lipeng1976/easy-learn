import 'dart:io';

import 'package:easy_learn_app/constants/parent_tab.dart';
import 'package:easy_learn_app/models/notification_model.dart';
import 'package:easy_learn_app/pages/parent/tabs/parent_me_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 2026-12-14 家长端「我的」tab 的判据。
///
/// 「加了一个 tab」本身证明不了什么 —— 把五项入口删了也只剩一个空页。
/// 所以这里钉住会静默出错的四件事：
///   ① 原头像菜单五项一个不少地落到「我的」tab（每项有明确路由落点）；
///   ② ima 同步 / 版本更新 / 测试版本验证只在「我的 > 设置」里，
///      不在「我的」页再复制一份降级逻辑；
///   ③ 顶栏头像菜单整个撤掉，个人信息图标也撤（入口只在「我的」tab，不重复）；
///   ④ 入口行只从公共 widget 出，学生 / 家长两端不再各画一套。
String read(String path) => File(path).readAsStringSync();

void main() {
  Get.testMode = true;

  group('家长端「我的」tab：头像菜单五项全部落地', () {
    test('五项入口的路由落点齐全，一个不丢', () {
      final src = read('lib/pages/parent/tabs/parent_me_tab.dart');
      for (final entry in [
        "onTapTo: '/profile'",
        "onTapTo: '/settings'",
        "onTapTo: '/binding'",
        "onTapTo: '/chat'",
        "onTapTo: '/help'",
      ]) {
        expect(src.contains(entry), isTrue,
            reason: '$entry 丢了 —— 原头像菜单里的这一项就没地方进了');
      }
      for (final label in ['个人信息', '设置', '伴学绑定', '伴学消息', '使用帮助']) {
        expect(src.contains("title: '$label'"), isTrue,
            reason: '$label 不在「我的」tab 里');
      }
    });

    test('ima / 版本只在设置页，「我的」页不复制第二份', () {
      final me = read('lib/pages/parent/tabs/parent_me_tab.dart');
      final codeOnly = me
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      // 「设置」这一行的副标题提到它们是可以的（那是说明文字），
      // 但不能出现 ImaSyncCard / UpdateCard / BetaUpdateCard 的实例化。
      expect(codeOnly.contains('ImaSyncCard('), isFalse);
      expect(codeOnly.contains('UpdateCard('), isFalse);
      expect(codeOnly.contains('BetaUpdateCard('), isFalse);
      expect(codeOnly.contains("onTapTo: '/settings'"), isTrue,
          reason: '四项设置必须有一条明确通往 /settings 的路');

      final settings = read('lib/pages/shared/settings_page.dart');
      expect(settings.contains('const ImaSyncCard()'), isTrue);
      expect(settings.contains('const UpdateCard()'), isTrue);
      expect(settings.contains('const BetaUpdateCard()'), isTrue);
      expect(settings.contains("role != 'teacher'"), isTrue,
          reason: '家长不是老师，ima 卡必须对家长可见');
    });

    test('底栏第五个是我的，通知落点不受加页影响', () {
      expect(ParentTab.values.length, 5);
      expect(ParentTab.values.last, ParentTab.me);
      expect(ParentTab.me.label, '我的');
      expect(ParentTab.me.icon, Icons.person_outline);
      // 加页不能把原来四类通知的落点挪了。
      expect(parentTabForNotification(NotificationType.wish), ParentTab.incentive);
      expect(parentTabForNotification(NotificationType.homework), ParentTab.overview);
      expect(parentTabForNotification(NotificationType.studyPlan), ParentTab.plans);
      expect(parentTabForNotification(NotificationType.review), ParentTab.review);
    });

    test('顶栏没有头像菜单，个人信息图标也已撤（入口只在「我的」tab）', () {
      final src = read('lib/pages/parent/widgets/parent_app_bar.dart');
      final codeOnly = src
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(codeOnly.contains('PopupMenuButton'), isFalse);
      // 2026-12-15：个人信息图标从顶栏撤掉，严格只保留「我的」tab 一处入口。
      expect(codeOnly.contains("tooltip: '个人信息'"), isFalse);
      expect(codeOnly.contains("Get.toNamed('/profile')"), isFalse);
    });

    test('入口行只有一份公共 widget，学生 / 家长都从它出', () {
      final tile = read('lib/widgets/me_entry_tile.dart');
      expect(tile.contains('class MeEntryTile'), isTrue);
      final student = read('lib/pages/student/tabs/me_tab.dart');
      final parent = read('lib/pages/parent/tabs/parent_me_tab.dart');
      for (final src in [student, parent]) {
        expect(src.contains('me_entry_tile.dart'), isTrue,
            reason: '两端必须共用同一份入口行，不能各画一套');
      }
      expect(student.contains('class _EntryTile'), isFalse,
          reason: '学生端的私有入口行要删掉，避免两份漂移');
    });
  });

  group('「我的」页可点', () {
    testWidgets('五个入口都渲染出来，设置看得到四项说明', (tester) async {
      await tester.pumpWidget(
        GetMaterialApp(home: Scaffold(body: ParentMeTab())),
      );
      await tester.pump();

      for (final label in ['个人信息', '设置', '伴学绑定', '伴学消息', '使用帮助']) {
        expect(find.text(label), findsOneWidget, reason: '$label 应该看得到');
      }
      expect(
        find.textContaining('ima 知识库同步 · 版本更新 · 测试版本验证'),
        findsOneWidget,
        reason: '设置这一行要说明它里面有哪几项，否则家长不知道去哪找 ima',
      );
      expect(find.byType(ListTile), findsNWidgets(5));
    });
  });
}
