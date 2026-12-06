import 'dart:convert';

import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/http_point_repository.dart';
import 'package:easy_learn_app/services/read_cache.dart';
import 'package:easy_learn_app/services/session_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 服务端「每行 balance」兜底判据。
///
/// 服务端 `queryLedger` 的明细只返最近 N 条（默认 50），但每一行都带一个
/// 全表聚合的 `balance`（`ALIVE` 口径：已排除被撤销的原记录与冲正笔）。
/// 老服务端没有独立的 `account` 字段，客户端**必须接住这个每行 balance** ——
/// 否则就会拿截断的 items 自己求和，把窗口外的活记录挤掉，余额越记越少。
///
/// 这里刻意让「items 求和」与「每行 balance」明显不同（9 vs 773），
/// 并放一条冲正记录进去 —— 任何一处回落到截断求和，断言立刻变红。
void main() {
  test('老服务端无 account：余额取每行 balance，不被截断 items 挤掉', () async {
    final repo = _repoWith(payload: ledgerPayload(includeAccount: false));
    final account = await repo.queryPointAccount('stu_1');

    expect(account.balance, 773, reason: '必须取服务端下发的全表 balance');
    expect(account.totalEarned, 24, reason: '累计获得只能从明细派生，别指望老服务端给');
    expect(account.entryCount, 3, reason: '笔数同样是明细口径，冲正/撤销不计');
  });

  test('每一行都带 balance：取第一行即可，不必逐行求和', () async {
    // 三行的 balance 故意给同一个值；若实现改成「求和」，结果会变成 2319。
    final payload = ledgerPayload(includeAccount: false);
    for (final row in payload['items'] as List) {
      (row as Map)['balance'] = 773;
    }
    final repo = _repoWith(payload: payload);
    expect((await repo.queryPointAccount('stu_1')).balance, 773);
  });

  test('冲正与已撤销记录被识别，且不进累计/笔数', () async {
    final repo = _repoWith(payload: ledgerPayload(includeAccount: false));
    final rows = await repo.queryPointLedger('stu_1');

    expect(rows, hasLength(5), reason: '明细照原样给 UI，撤销/冲正都要留着');
    expect(rows.where((e) => e.isReversal), hasLength(1));
    expect(rows.where((e) => e.isReversed), hasLength(1));
    expect(rows.first.balance, 773, reason: '每行 balance 要解析进模型');
  });

  test('新服务端有 account：仍以 account 为准（四个字段齐全）', () async {
    final repo = _repoWith(payload: ledgerPayload(includeAccount: true));
    final account = await repo.queryPointAccount('stu_1');

    expect(account.balance, 49, reason: 'account 字段是最新口径，优先级最高');
    expect(account.totalEarned, 60);
    expect(account.totalSpent, 11);
    expect(account.entryCount, 12);
  });

  test('真·老服务端既无 account 也无每行 balance：才退回 items 求和', () async {
    final payload = ledgerPayload(includeAccount: false);
    for (final row in payload['items'] as List) {
      (row as Map).remove('balance');
    }
    final repo = _repoWith(payload: payload);
    // 三条活记录：+10、+8、+6 = 24；冲正与已撤销的都被 PointAccount.fromLedger 跳过。
    expect((await repo.queryPointAccount('stu_1')).balance, 24);
  });

  test('存量坏缓存缺 account：强制打真网络拿权威值，累计不从截断明细派生', () async {
    // 这正是「一瞬间对了，刷新又变回 159/120」的尾巴：
    // 服务端修复前预取落盘的缓存缺 account。它命中时若直接按行 balance +
    // 截断明细派生，余额看着对(773)、累计却错(24)。必须绕过缓存重取一次。
    final stale = ledgerPayload(includeAccount: false);
    final fresh = ledgerPayload(includeAccount: true); // account: 49/60/11/12
    var call = 0;
    final client = DataApiClient(
      config: const DataConfig(
        baseUrl: 'http://127.0.0.1:8788',
        requestTimeout: Duration(seconds: 5),
      ),
      session: _Session(),
      httpClient: MockClient((request) async {
        call += 1;
        // 第一次：坏缓存进来的那次响应（无 account）；其后：真网络（有 account）。
        final payload = call == 1 ? stale : fresh;
        return http.Response(
          jsonEncode({'ok': true, 'data': payload}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
      cache: _Cache(),
    );
    final repo = HttpPointRepository(client);

    // 先把缺 account 的载荷铺进缓存（模拟服务端修复前落盘的旧缓存）。
    await client.getJson('/data/points/ledger', query: {'studentId': 'stu_1'});
    final account = await repo.queryPointAccount('stu_1');

    expect(account.balance, 49, reason: '必须拿到真网络的 account，不是坏缓存那行的 773');
    expect(account.totalEarned, 60, reason: '累计获得来自权威 account');
    expect(call, 2, reason: '缺 account 时必须真的再打一次网络，而不是直接派生');
  });
}

class _Session extends SessionStore {
  @override
  Future<void> initialize() async {}
  @override
  String? get token => 't';
  @override
  Map<String, dynamic>? get user => const {'id': 'par_1', 'role': 'parent'};
  @override
  Future<void> save({required String token, required Map<String, dynamic> user}) async {}
  @override
  Future<void> clear() async {}
}

class _Cache extends BaseReadCache {
  final Map<String, String> _store = {};
  @override
  Future<String?> readFromPlatform() async => _store['main'];
  @override
  Future<bool> writeToPlatform(String payload) async {
    _store['main'] = payload;
    return true;
  }
  @override
  Future<void> clearPlatform() async => _store.clear();
}

/// 明细 items 只给 4 条（其中一条冲正、一条已撤销），活记录求和 = 24。
/// 但服务端下发的权威 balance = 773 —— 明显不同，才能验出「用哪个」。
Map<String, dynamic> ledgerPayload({required bool includeAccount}) {
  final items = [
    _row('pl_1', 10),
    _row('pl_2', 8),
    _row('pl_3', 6),
    // 冲正笔：reversalOf 非空，points 为负
    _row('pl_4', -10, reversalOf: 'pl_0'),
    // 已撤销的原记录：reversedAt 非空
    _row('pl_5', 7, reversedAt: '2026-11-29T11:24:00Z'),
  ];
  return {
    'items': items,
    if (includeAccount)
      'account': {
        'balance': 49,
        'totalEarned': 60,
        'totalSpent': 11,
        'entryCount': 12,
      },
  };
}

Map<String, dynamic> _row(
  String id,
  int points, {
  String reversalOf = '',
  String? reversedAt,
}) =>
    {
      'id': id,
      'studentId': 'stu_1',
      'action': 'parentReward',
      'points': points,
      'reason': '测试流水',
      'idempotencyKey': '',
      'reversalOf': reversalOf,
      'refType': '',
      'refId': '',
      'createdAt': '2026-12-06T02:00:00Z',
      'createdBy': 'parent_1',
      'reversedAt': reversedAt,
      // 服务端每行的全表聚合余额；测试里和 items 求和故意拉开差距。
      'balance': 773,
    };

HttpPointRepository _repoWith({required Map<String, dynamic> payload}) {
  final client = DataApiClient(
    config: const DataConfig(
      baseUrl: 'http://127.0.0.1:8788',
      requestTimeout: Duration(seconds: 5),
    ),
    httpClient: MockClient((request) async => http.Response(
          jsonEncode({'ok': true, 'data': payload}),
          200,
          headers: {'content-type': 'application/json'},
        )),
  );
  return HttpPointRepository(client);
}
