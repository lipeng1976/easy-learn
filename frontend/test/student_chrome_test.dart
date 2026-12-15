import 'dart:io';

import 'package:easy_learn_app/controllers/notification_controller.dart';
import 'package:easy_learn_app/models/daily_comment_model.dart';
import 'package:easy_learn_app/models/notification_model.dart';
import 'package:easy_learn_app/pages/student/student_home_page.dart';
import 'package:easy_learn_app/pages/student/tabs/me_tab.dart';
import 'package:easy_learn_app/repositories/notification_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 2026-12-15 学生端顶栏整体撤掉后的判据。
///
/// 撤顶栏不是删功能：原来顶栏上的「消息通知」与「个人信息」都必须有新落点，
/// 未读信号也不能跟着消失。判据盯四件会静默出错的事：
///   ① 学生首页不再有 AppBar（也没有残留的通知 / 个人信息图标）；
///   ② 没有 AppBar 后正文自己套了 SafeArea（否则内容会钻到状态栏下面）；
///   ③ 「消息通知」入口在「我的」tab，未读份数会显示；
///   ④ 底栏「我的」图标在未读 > 0 时带红点、为 0 时没有。
String read(String path) => File(path).readAsStringSync();

String codeOnly(String src) => src
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

class _FakeNotificationRepo implements NotificationRepository {
  _FakeNotificationRepo(this.items);

  final List<AppNotificationModel> items;

  @override
  Future<List<AppNotificationModel>> queryNotifications({String? userId}) async =>
      List.of(items);

  @override
  Future<void> insertNotification(AppNotificationModel notification) async {}

  @override
  Future<void> markNotificationRead(String id) async {}

  @override
  Future<int> markAllNotificationsRead({String? userId}) async => 0;

  @override
  Future<void> insertDailyComment(DailyCommentModel comment) async {}

  @override
  Future<List<DailyCommentModel>> queryDailyComments() async => const [];
}

AppNotificationModel _notice(String id, {bool read = false}) {
  return AppNotificationModel(
    id: id,
    title: '标题 $id',
    body: '内容 $id',
    createdAt: DateTime(2026, 12, 15, 12),
    isRead: read,
    type: NotificationType.system,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(() {
    if (Get.isRegistered<NotificationController>()) {
      Get.delete<NotificationController>(force: true);
    }
  });

  group('① 学生首页顶栏已整个撤掉', () {
    test('没有 AppBar，也没有残留的通知 / 个人信息图标', () {
      final home = codeOnly(read('lib/pages/student/student_home_page.dart'));
      expect(home.contains('appBar:'), isFalse, reason: '学生端不该再留顶栏');
      expect(home.contains('AppBar('), isFalse, reason: '学生端不该再留顶栏');
      expect(home.contains("tooltip: '消息通知'"), isFalse);
      expect(home.contains("tooltip: '个人信息'"), isFalse);
      expect(home.contains("Get.toNamed('/profile')"), isFalse,
          reason: '个人信息入口只在「我的」tab，首页不再重复');
      // 没有 AppBar 自动让状态栏，正文必须自己套 SafeArea。
      expect(home.contains('SafeArea('), isTrue,
          reason: '撤掉 AppBar 后正文不套 SafeArea 会钻到状态栏下面');
    });

    test('通知与未读信号有落点：我的页入口 + 底栏我的图标红点', () {
      final home = codeOnly(read('lib/pages/student/student_home_page.dart'));
      final me = codeOnly(read('lib/pages/student/tabs/me_tab.dart'));
      expect(home.contains('StudentMeNavIcon('), isTrue,
          reason: '底栏「我的」图标要带未读红点');
      expect(home.contains('notificationController.unreadCount'), isTrue,
          reason: '红点必须读真实未读数，不能写死');
      expect(me.contains('StudentNotificationsEntry()'), isTrue);
      expect(me.contains("Get.toNamed('/notifications')"), isTrue,
          reason: '撤掉顶栏铃铛后，/notifications 必须在「我的」tab 有入口');
      expect(me.contains("title: '消息通知'"), isTrue);
    });
  });

  group('② 底栏「我的」图标未读红点', () {
    testWidgets('未读为 0 时没有红点，大于 0 时出现一个圆形红点', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: StudentMeNavIcon(unreadCount: 0))),
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
        findsNothing,
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: StudentMeNavIcon(unreadCount: 3))),
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.person_outline), findsOneWidget);
    });
  });

  group('③ 「我的」tab 的消息通知入口', () {
    testWidgets('有未读时副标题写份数，读掉一条后跟着变', (tester) async {
      final controller = NotificationController(
        database: _FakeNotificationRepo([
          _notice('n1'),
          _notice('n2'),
          _notice('n3', read: true),
        ]),
      );
      Get.put(controller);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: StudentNotificationsEntry())),
      );
      await tester.pumpAndSettle();

      expect(find.text('消息通知'), findsOneWidget);
      expect(find.text('2 条未读'), findsOneWidget);

      await controller.markAsRead('n1');
      await tester.pump();
      expect(find.text('1 条未读'), findsOneWidget);
    });

    testWidgets('没有通知控制器时入口仍在，不会因环境不同而消失', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: StudentNotificationsEntry())),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('消息通知'), findsOneWidget);
      expect(find.text('作业、复习与家长提醒'), findsOneWidget);
    });
  });
}
