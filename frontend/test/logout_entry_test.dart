// ignore_for_file: unused_import, unused_element
// ↑ 文件末尾 [_StubPointRepo] / [_StubUserRepo] / [_StubRelationshipRepo]
// 三个假仓储**有意保留但暂无引用**（理由见它们自己的文档注释），
// [_StubUserRepo] 用到的 `profile_controller` import 也一并保留 ——
// 页面哪天长出查库分支，直接重新注入即可。

import 'dart:io';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/notification_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/controllers/profile_controller.dart';
import 'package:easy_learn_app/models/chat_message_model.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/relationship_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/models/user_profile_model.dart';
import 'package:easy_learn_app/pages/shared/settings_page.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:easy_learn_app/repositories/relationship_repository.dart';
import 'package:easy_learn_app/repositories/user_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/db_test_helper.dart';

/// 「退出登录」。
///
/// 在它之前，整套登出机制（`AuthController` / `AuthService` / `HttpAuthApi`）
/// 都是齐的，**只是没有任何界面调它** —— 全仓 `logout()` 的调用点只有一处，
/// 在 `test/cloud_live_test.dart` 里。所以这个功能缺失的形态是
/// 「用户找不到地方退出」，不是「点了没反应」。
///
/// 分两组测：
///
/// - **清理行为**用纯 `test()` 直接调控制器，跑在真时钟上。
/// - **界面**用 `testWidgets`：入口在不在、有没有确认、确认后去哪儿。
///   界面这组**把数据源换成假仓储**，理由见 [_StubUserRepo] 上面那段。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  Directory? tempDir;

  setUp(() async {
    tempDir = await setUpTestDatabase();
  });

  tearDown(() async {
    Get.reset();
    final dir = tempDir;
    if (dir != null) await tearDownTestDatabase(dir);
  });

  UserModel student() => UserModel(
    id: 'stu_001',
    name: '林小宇',
    phone: '13800000001',
    role: 'student',
    avatar: '👦',
  );

  group('退出登录要清的东西', () {
    test('身份清空、账号级缓存清空', () async {
      final auth = Get.put(AuthController());
      auth.currentUser.value = student();

      // 造出「有内容」的前置状态。这两处都不随路由回收：
      // `PointController` 是 `permanent: true`，`NotificationController`
      // 注册在 `app.dart`（那一刻还没有任何路由）。
      final points = PointController.to;
      await points.loadFor('stu_001');
      expect(points.studentId.value, 'stu_001', reason: '前置：缓存里确实有东西');

      final notifications = Get.put(NotificationController());
      expect(notifications.notifications, isNotEmpty, reason: '前置：演示通知是广播，对谁都可见');

      await auth.logout();

      expect(auth.currentUser.value, isNull);
      expect(
        points.studentId.value,
        isEmpty,
        reason: '不清的话，换账号后积分余额还是上一个人的 —— 界面正常，数字是别人的',
      );
      expect(points.ledger, isEmpty);
      expect(
        notifications.notifications,
        isEmpty,
        reason: '同上：不清的话，下一个登录者在自己的通知拉回来之前看到的是上一个人的列表',
      );
    });

  });

  group('设置页上的入口', () {
    /// 装载设置页，并把 [AuthController] 换成带身份的实例。
    ///
    /// ## 这一页不读库，为什么还要 `pump` 两帧
    ///
    /// `SettingsPage` 没有 `initState`，整棵树的身份都来自
    /// `Get.find<AuthController>()`；卡片、对话框、按钮文案全在第一次 build
    /// 里渲染完毕。两帧只是让 `setState` 与路由切换有地方落。
    ///
    /// ⚠️ 这一页会被 `MaterialApp(home: SettingsPage())` 直接装进裸树里，
    /// 那种环境下没有登录态 —— 所以页面用 `Get.isRegistered` 守卫，
    /// 而不是无条件 `Get.find`（6e6b676 的教训）。
    /// 下面这句 `identical` 断言要钉住的是：页面取的**就是**注入的那一份。
    Future<AuthController> openSettings(WidgetTester tester) async {
      final auth = Get.put(AuthController());
      auth.currentUser.value = student();

      // 用 `home:` 而不是 `initialRoute:` + `getPages:` 装入首屏。
      // 实测后者在这个环境下**什么都不渲染**（树里连 AppBar 都没有），
      // 而失败形态很不明显：只有 `find` 找不到东西。
      // `getPages` 仍然要给：退出登录最后一步是 `Get.offAllNamed('/login')`，
      // 它要能在路由表里找到这一条。
      await tester.pumpWidget(
        GetMaterialApp(
          home: const SettingsPage(),
          getPages: [
            GetPage(
              name: '/login',
              page: () => const Scaffold(
                body: Center(child: Text('登录页')),
              ),
            ),
          ],
        ),
      );

      // 卡片与对话框里的身份串都取自这一份 —— 它不是从库里查出来的，
      // 所以「页面显示的账号」与「注入进去的账号」必须是同一个对象。
      expect(
        identical(Get.find<AuthController>(), auth),
        isTrue,
        reason: '设置页必须用注入进来的那一份身份，而不是它自己查库新建的',
      );

      await tester.pump();
      await tester.pump();
      return auth;
    }

    Finder entry() => find.widgetWithText(OutlinedButton, '退出登录');
    Finder confirm() => find.widgetWithText(TextButton, '退出登录');

    /// 滚到底把「退出登录」卡露出来。
    ///
    /// 它按危险动作约定置底，默认 800×600 视口装不下整页，`ListView` 不会
    /// 为屏幕外的条目建 element —— 不滚的话 `find` 直接找不到，看起来像
    /// 「入口没了」。滚动只影响测试视口，不影响用户看到的位置。
    Future<void> revealSignOut(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        entry(),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('入口在，并且写明了要退出哪个账号（置底）', (tester) async {
      await openSettings(tester);
      await revealSignOut(tester);

      expect(find.text('退出当前账号'), findsOneWidget);
      expect(entry(), findsOneWidget);
      // 只写「退出登录」是不够的：同一台设备上家长和学生轮流登录是常态，
      // 用户需要能确认自己要走的不是孩子那个号。手机号打码，不印 PII。
      expect(find.text('当前登录：林小宇 · 学生（138****0001）'), findsOneWidget);
    });

    testWidgets('按约定置底：排序在「账号与安全」等设置条目之后', (tester) async {
      // 撑高视口让整页一次性建完，直接比较纵向位置，不依赖懒加载。
      await tester.binding.setSurfaceSize(const Size(800, 2600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await openSettings(tester);

      final signOutY = tester.getTopLeft(find.text('退出当前账号')).dy;
      final accountY = tester.getTopLeft(find.text('账号与安全')).dy;
      final ttsY = tester.getTopLeft(find.text('朗读设置')).dy;
      expect(signOutY, greaterThan(accountY),
          reason: '退出登录是危险动作，不能排在最新要改的「账号与安全」前面');
      expect(signOutY, greaterThan(ttsY),
          reason: '退出登录必须排在所有普通设置条目之后（最底部）');
    });

    testWidgets('退出前必须确认一次；取消则什么都不发生', (tester) async {
      final auth = await openSettings(tester);
      await revealSignOut(tester);

      await tester.tap(entry());
      await tester.pumpAndSettle();
      expect(find.text('退出登录？'), findsOneWidget);
      // 对话框里也写清退出的是谁 —— 这是用户唯一一次「确认」的机会。
      // 用带前缀的整句而不是只搜身份串：卡片上也有一模一样的身份串。
      expect(
        find.textContaining('将退出当前账号：林小宇 · 学生（138****0001）'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();

      // 「什么都不发生」= 还停在这一页、还带着身份。
      // （不断言 `Get.currentRoute`：首屏是用 `home:` 装的，那个值是 '/'。）
      expect(find.text('退出当前账号'), findsOneWidget);
      expect(auth.currentUser.value, isNotNull, reason: '取消不该把人退出去');
    });

    testWidgets('确认后回到登录页', (tester) async {
      final auth = await openSettings(tester);
      await revealSignOut(tester);

      await tester.tap(entry());
      await tester.pumpAndSettle();
      await tester.tap(confirm());
      await tester.pumpAndSettle();

      expect(find.text('登录页'), findsOneWidget);
      expect(auth.currentUser.value, isNull);
    });
  });
}

/// ## 这一组用例的假仓储
///
/// 只实现被测路径真正会调到的那几个方法，其余**显式抛 `UnimplementedError`**
/// 而不是返回空值：返回空值的话，「页面开始调别的方法了」会安静地变成一个
/// 空列表，测试照样绿；抛错则当场指出是哪一条漏了。
///
/// `PointController` / `ProfileController` 都把数据源做成构造参数
/// （见各自的 `repository` / `users` + `relationships`），正是为了这种用法。
///
/// ⚠️ 这三个类目前**没有任何一处引用** —— 退出登录的入口搬到设置页之后，
/// 那一页不再读库（没有 `initState`、不 `Get.put` 任何控制器），
/// 第一组用例直接 `await points.loadFor(...)` 走的是真库。
/// 留着是因为「被测页面哪天又长了查库的分支」是这一组最现实的回归面：
/// 到那时把它们重新注入即可，未实现分支会当场报出是哪一条漏了。
class _StubPointRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async => [];

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => [];

  // 本文件只测退出登录，用不到行为配置；返回空表等价于「没配过行为」。
  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async =>
      const [];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async => null;

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}

  @override
  Future<void> upsertPointRule(PointRule rule) async {}
}

class _StubUserRepo implements UserRepository {
  @override
  Future<UserProfileModel?> queryUserProfile(String userId) async =>
      UserProfileModel(
        userId: userId,
        name: '林小宇',
        gender: '男',
        grade: '五年级',
        hobbies: const ['阅读'],
        bio: '喜欢数学',
      );

  @override
  Future<List<Map<String, dynamic>>> queryUsersByIds(List<String> ids) async =>
      const [];

  @override
  Future<void> updateUserProfile(UserProfileModel profile) async {}
}

class _StubRelationshipRepo implements RelationshipRepository {
  @override
  Future<List<RelationshipModel>> queryRelationships(String userId) async =>
      const [];

  @override
  Future<RelationshipModel> createRelationshipInvitation({
    required String senderId,
    required String targetPhone,
  }) => throw UnimplementedError('这一组用例不涉及发邀请');

  @override
  Future<void> updateRelationshipStatus({
    required String id,
    required RelationshipStatus status,
  }) => throw UnimplementedError('这一组用例不涉及改关系状态');

  @override
  Future<void> revokeRelationship({required String id}) =>
      throw UnimplementedError('这一组用例不涉及解除结伴');

  @override
  Future<List<ChatMessageModel>> queryChatMessages({
    required String relationshipId,
    required String requesterId,
  }) => throw UnimplementedError('这一组用例不涉及聊天');

  @override
  Future<ChatMessageModel> sendChatMessage({
    required String relationshipId,
    required String senderId,
    required String content,
  }) => throw UnimplementedError('这一组用例不涉及聊天');
}
