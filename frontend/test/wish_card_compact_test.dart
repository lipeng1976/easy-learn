import 'package:easy_learn_app/constants/app_colors.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/wish_model.dart';
import 'package:easy_learn_app/pages/parent/tabs/wishes_parent_tab.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 家长心愿页的紧凑彩色框。
///
/// ## 为什么要单独盯
///
/// 这一页此前每张卡都是白底 + 16px 四周 + 每段一个 SizedBox(8/10)，
/// 一屏放不下两条。改成「语义色 8% 叠白卡 + 35% 边框 + 徽标」后，
/// 配色/紧凑全靠肉眼——改回白卡、或徽标与状态行写成同一句话，
/// 都不会让任何既有判据变红。本文件把这两件事变成可证伪的断言。
const studentId = 's_1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(() async {
    Get.closeAllSnackbars();
    Get.reset();
  });

  WishModel wish({
    required String id,
    required String title,
    bool parentConfirmed = false,
    bool studentConfirmed = false,
    DateTime? expectedDate,
    DateTime? redeemedAt,
    DateTime? redeemRequestedAt,
  }) =>
      WishModel(
        id: id,
        title: title,
        description: '攒了很久的一个心愿',
        isPublic: true,
        parentConfirmed: parentConfirmed,
        studentConfirmed: studentConfirmed,
        isArchived: false,
        studentId: studentId,
        pointCost: 3,
        expectedDate: expectedDate,
        redeemedAt: redeemedAt,
        redeemRequestedAt: redeemRequestedAt,
      );

  /// 只为拿到一个不连库的 ParentController。`loadData` 摘掉，
  /// `wishes` 直接塞进内存；心愿页只读这两个东西。
  Future<void> openWith(WidgetTester tester, List<WishModel> wishes) async {
    Get.put(PointController(repository: _StubPointRepo()), permanent: true);
    final parent = Get.put<ParentController>(_NoLoadParentController());
    parent.wishes.value = wishes;
    parent.selectedStudentId.value = studentId;
    await tester.pumpWidget(
      GetMaterialApp(home: Scaffold(body: const WishesParentTab())),
    );
    await tester.pump();
  }

  /// 心愿卡的外框：BoxDecoration 同时带圆角与边框。
  BoxDecoration cardDecoration(WidgetTester tester, String id) {
    final Container card = tester.widget(find.byKey(ValueKey('wish-card-$id')));
    return card.decoration as BoxDecoration;
  }

  group('彩色框：配色随状态走，反面仍绿', () {
    testWidgets('孩子申请兑现 → 橙色边框（待家长处理）', (tester) async {
      await openWith(tester, [
        wish(
          id: 'w_pending',
          title: '申请中的心愿',
          parentConfirmed: true,
          redeemRequestedAt: DateTime.now(),
        ),
      ]);

      final deco = cardDecoration(tester, 'w_pending');
      expect(
        (deco.border! as Border).top.color,
        AppColors.warning.withValues(alpha: 0.35),
        reason: '申请兑现要用警示色，家长一眼看得出「这需要我处理」',
      );
      expect(deco.color, isNot(Colors.white), reason: '不再是白卡');
    });

    testWidgets('已兑现 → 绿色边框，且不再标逾期', (tester) async {
      await openWith(tester, [
        wish(
          id: 'w_done',
          title: '已经兑现的心愿',
          expectedDate: DateTime.now().subtract(const Duration(days: 30)),
          redeemedAt: DateTime.now(),
        ),
      ]);

      final deco = cardDecoration(tester, 'w_done');
      expect(
        (deco.border! as Border).top.color,
        AppColors.success.withValues(alpha: 0.35),
        reason: '已了结的心愿不该还顶着红色警示',
      );
      expect(find.textContaining('已逾期'), findsNothing);
    });

    testWidgets('逾期未兑现 → 红色边框', (tester) async {
      await openWith(tester, [
        wish(
          id: 'w_late',
          title: '拖了很久的心愿',
          expectedDate: DateTime.now().subtract(const Duration(days: 5)),
        ),
      ]);

      final deco = cardDecoration(tester, 'w_late');
      expect(
        (deco.border! as Border).top.color,
        AppColors.danger.withValues(alpha: 0.35),
      );
    });
  });

  group('徽标短词不与状态行撞车', () {
    testWidgets('同屏只有一个「孩子申请兑现」，徽标用「申请兑现」', (tester) async {
      await openWith(tester, [
        wish(
          id: 'w_pending',
          title: '申请中的心愿',
          parentConfirmed: true,
          redeemRequestedAt: DateTime.now(),
        ),
      ]);

      expect(find.text('申请兑现'), findsOneWidget, reason: '徽标短词在');
      expect(
        find.text('孩子申请兑现'),
        findsOneWidget,
        reason: '状态行文案不能被徽标重复，否则同屏两句一样的话',
      );
    });

    testWidgets('已兑现只出现一次「已兑现」，徽标用「达成」', (tester) async {
      await openWith(tester, [
        wish(
          id: 'w_done',
          title: '已经兑现的心愿',
          redeemedAt: DateTime.now(),
        ),
      ]);

      expect(find.text('达成'), findsOneWidget);
      expect(find.text('已兑现'), findsOneWidget);
    });
  });
}

class _NoLoadParentController extends ParentController {
  @override
  Future<void> loadData() async {}
}

class _StubPointRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async => [];

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => [];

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
