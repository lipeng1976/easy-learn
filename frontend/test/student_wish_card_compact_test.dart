import 'package:easy_learn_app/constants/app_colors.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/controllers/student_controller.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/models/wish_model.dart';
import 'package:easy_learn_app/pages/student/tabs/wish_tab.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 学生端心愿卡的紧凑彩色框。与家长端判据对称：
/// 配色/徽标全靠肉眼的话，改回白卡不会让任何既有判据变红。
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

  Future<void> openWith(WidgetTester tester, List<WishModel> wishes) async {
    Get.put(PointController(repository: _StubPointRepo()), permanent: true);
    final student = Get.put<StudentController>(_NoLoadStudentController());
    student.wishes.value = wishes;
    await tester.pumpWidget(
      GetMaterialApp(home: Scaffold(body: const WishTab())),
    );
    await tester.pump();
  }

  BoxDecoration cardDecoration(WidgetTester tester, String id) {
    final Container card = tester.widget(find.byKey(ValueKey('wish-card-$id')));
    return card.decoration as BoxDecoration;
  }

  group('彩色框：配色随状态走，反面仍绿', () {
    testWidgets('申请中 → 橙色边框', (tester) async {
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
      );
      expect(deco.color, isNot(Colors.white));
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
    testWidgets('申请中徽标用「申请中」，状态行仍是「已申请兑换，等家长确认」', (tester) async {
      await openWith(tester, [
        wish(
          id: 'w_pending',
          title: '申请中的心愿',
          parentConfirmed: true,
          redeemRequestedAt: DateTime.now(),
        ),
      ]);
      expect(find.text('申请中'), findsOneWidget);
      expect(find.text('已申请兑换，等家长确认'), findsOneWidget);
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

class _NoLoadStudentController extends StudentController {
  @override
  Future<void> loadData() async {}
}

class _StubPointRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async => [];
  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => [];
  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async => const [];
  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}
  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}
  @override
  Future<PointLedgerEntry?> findActivePointEntry({required String studentId, required String idempotencyKey}) async => null;
  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;
  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}
  @override
  Future<void> upsertPointRule(PointRule rule) async {}
}
