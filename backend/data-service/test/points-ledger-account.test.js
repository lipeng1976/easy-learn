import { test } from 'node:test';
import assert from 'node:assert/strict';

import { queryLedger } from '../src/routes/points.js';

/**
 * 积分余额的「截断陷阱」判据。
 *
 * `/data/points/ledger` 默认只返最近 50 条流水（明细画列表够用），但余额
 * 必须由**全表**聚合给出。曾经客户端拿那 50 条自己求和：李雨霏有 258 条，
 * 今天多记 3 笔就把最早 3 笔挤出窗口，余额从 49 掉到 39 —— 不报错、只表现为
 * 「分自己变少了」，最难查的那类静默失败。
 *
 * 这里用假 client 把两种结果刻意做成**明显不同**（items 9 分 / account 49 分），
 * 于是任何一处回落去用 items 求和都会当场变红。
 */

function fakeClient() {
  const sqls = [];
  const row = (id, points) => ({
    id,
    student_id: 'stu_001',
    action: 'checkin',
    points,
    reason: '完成练习',
    idempotency_key: `k_${id}`,
    reversal_of: '',
    ref_type: '',
    ref_id: '',
    created_at: new Date('2026-12-06T02:00:00Z'),
    created_by: 'stu_001',
    reversed_at: null,
  });
  return {
    sqls,
    async query(sql) {
      sqls.push(sql);
      if (/entry_count/.test(sql)) {
        return {
          rows: [{
            balance: 49,
            total_earned: 60,
            total_spent: 11,
            entry_count: 12,
          }],
        };
      }
      // 最近 3 条，加起来只有 9 分 —— 刻意与 account.balance 不同。
      return { rows: [row('pl_3', 3), row('pl_2', 3), row('pl_1', 3)] };
    },
  };
}

const ctx = { students: ['stu_001'], visibleStudents: ['stu_001'] };

test('account 来自全表聚合，不是截断 items 的求和', async () => {
  const res = await queryLedger(fakeClient(), ctx, {});

  assert.equal(res.items.length, 3, 'items 仍按 limit 截断');
  assert.equal(
    res.items.reduce((sum, item) => sum + item.points, 0),
    9,
    '前提：截断列表的和明显小于真余额',
  );
  assert.equal(res.account.balance, 49, '余额必须取全表聚合，不能取 items 的 9 分');
  assert.equal(res.account.totalEarned, 60);
  assert.equal(res.account.totalSpent, 11);
  assert.equal(res.account.entryCount, 12);
});

test('account 的 SQL 排除撤销与冲正，并限定在可见学生内', async () => {
  const client = fakeClient();
  await queryLedger(client, ctx, {});

  const accountSql = client.sqls.find((sql) => /entry_count/.test(sql));
  assert.ok(accountSql, '必须发出独立的聚合查询');
  assert.match(accountSql, /reversed_at is null and reversal_of = ''/);
  assert.match(accountSql, /student_id = any\(\$1::text\[\]\)/);

  const ledgerSql = client.sqls.find((sql) => /limit \$2/.test(sql));
  assert.ok(ledgerSql, '明细列表仍要走 limit，别把 258 条全拉下来');

  // 每一行下发的 balance 是老客户端的兜底余额，必须与 account 同一口径：
  // 排除被撤销的原记录 + 冲正笔。少一个条件，老客户端就会把撤销算成
  // 「减两次」（不报错，只表现为余额不对）。
  const rowBalanceMatch = ledgerSql.match(
    /\(select coalesce\(sum\(points\), 0\)::int from point_ledger p2\s+where p2\.student_id = p1\.student_id and ([^)]+)\)\s+as balance/,
  );
  assert.ok(rowBalanceMatch, '明细行必须带全表聚合的 balance 给老客户端兜底');
  assert.match(
    rowBalanceMatch[1],
    /p2\.reversed_at is null and p2\.reversal_of = ''/,
    '每行 balance 必须按 ALIVE 口径排除撤销与冲正',
  );
});
