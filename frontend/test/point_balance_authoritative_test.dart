import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:easy_learn_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 积分余额的「截断陷阱」判据。
///
/// 服务端 `/data/points/ledger` 默认只返最近 50 条流水（明细列表够用），
/// 但余额必须取全表聚合。假仓储刻意把两者做成**明显不同**：
///   · queryPointLedger → 3 条，共 9 分；
///   · queryPointAccount → 49 分。
/// 于是只要哪处回落去拿流水求和，断言就会当场变红。
void main() {
  test('loadFor 的余额取权威 account，不取截断流水求和', () async {
    final points = PointController(repository: _TruncatedRepo());

    await points.loadFor('stu_001');

    expect(points.ledger, hasLength(3), reason: '明细仍是截断列表');
    expect(
      points.ledger.fold<int>(0, (sum, e) => sum + e.points),
      9,
      reason: '前提：截断列表的和明显不是真余额',
    );
    expect(points.account.value.balance, 49, reason: '余额必须取服务端全表聚合');
    expect(points.account.value.totalEarned, 60);
    expect(points.account.value.entryCount, 12);
  });

  test('balanceOf 也走权威来源（心愿够不够扣就靠它）', () async {
    final points = PointController(repository: _TruncatedRepo());
    expect(await points.balanceOf('stu_001'), 49);
  });

  test('没有 PointAccountSource 的仓储仍从流水派生（本地库/旧桩不回归）', () async {
    final points = PointController(repository: _LocalStyleRepo());
    await points.loadFor('stu_001');
    expect(points.account.value.balance, 9);
  });

  test('真机入口：DatabaseService 门面必须把权威 account 透出来', () {
    // PointController.to 默认注入 DatabaseService.instance，不是 HttpPointRepository。
    // 门面漏实现 PointAccountSource 时，真机只会拿截断的 50 条求和 —— 服务端
    // 返回 773、界面显示 39，而且所有直接注入 HttpPointRepository 的单测全绿。
    expect(
      DatabaseService.instance,
      isA<PointAccountSource>(),
      reason: '门面不实现这个接口，控制器永远走不到服务端全表聚合',
    );
  });
}

/// 模拟服务端仓储：明细被截断，余额另有权威来源。
class _TruncatedRepo implements PointRepository, PointAccountSource {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async => [
        for (var i = 0; i < 3; i++)
          PointLedgerEntry(
            id: 'pl_$i',
            studentId: studentId,
            action: 'checkin',
            points: 3,
            reason: '完成练习',
            createdAt: DateTime(2026, 12, 6, 10, 20 + i),
          ),
      ];

  @override
  Future<PointAccount> queryPointAccount(String studentId) async =>
      const PointAccount(
        balance: 49,
        totalEarned: 60,
        totalSpent: 11,
        entryCount: 12,
      );

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => const [];

  @override
  Future<void> upsertPointRule(PointRule rule) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async =>
      null;

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}

  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async =>
      const [];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}
}

/// 模拟本地 SQLite 仓储：全量流水，没有权威 account 接口。
class _LocalStyleRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async => [
        for (var i = 0; i < 3; i++)
          PointLedgerEntry(
            id: 'pl_$i',
            studentId: studentId,
            action: 'checkin',
            points: 3,
            reason: '完成练习',
            createdAt: DateTime(2026, 12, 6, 10, 20 + i),
          ),
      ];

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => const [];

  @override
  Future<void> upsertPointRule(PointRule rule) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async =>
      null;

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}

  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async =>
      const [];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}
}
