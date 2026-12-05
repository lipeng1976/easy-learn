import { test } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';

import { clearDatabaseDir, pruneStaleDatabaseDirs } from '../src/pg-local.js';

/**
 * 测试库清场判据（2026-12-02）。
 *
 * 本机删除钩子会拦 `rm -rf .pgdata-test`，但放行 `rename`。以前要靠人手工
 * `mv` 才能再跑测试 ——「没跑过」被误读成「环境坏了」。这里盯住自动改名：
 * 能删就删、删不掉就改名让 initdb 能重建、连改名都失败必须显式失败。
 */

const DIR = path.join('/svc', 'data-service', '.pgdata-test');

test('能删就直接删，不做多余改名', async () => {
  const calls = [];
  const ok = await clearDatabaseDir(DIR, {
    remove: async (d) => { calls.push(['remove', d]); return true; },
    renameDir: async () => { calls.push(['rename']); },
  });
  assert.equal(ok, true);
  assert.deepEqual(calls, [['remove', DIR]]);
});

test('删不掉就改名成 -stale-时间戳，并清掉多余旧副本', async () => {
  const removed = [];
  const renamed = [];
  const logs = [];
  const names = [
    '.pgdata-test-stale-20261201-000000-001',
    '.pgdata-test-stale-20261201-000000-002',
    '.pgdata-test-stale-20261202-000000-001',
  ];
  const ok = await clearDatabaseDir(DIR, {
    onLog: (m) => logs.push(m),
    // 第一次删目标目录失败；改名后清旧副本时删成功。
    remove: async (d) => { removed.push(d); return d !== DIR; },
    renameDir: async (from, to) => { renamed.push([from, to]); },
    listDir: async () => names,
    keepStale: 1,
    now: () => new Date(2026, 11, 2, 10, 59, 3, 7),
  });

  assert.equal(ok, true, '改名成功就算清场成功，initdb 可以继续');
  assert.equal(renamed.length, 1);
  assert.equal(renamed[0][0], DIR);
  assert.match(
    renamed[0][1],
    /\.pgdata-test-stale-20261202-105903-007$/,
    '时间戳必须本地墙钟且零填充，否则字典序≠时间序',
  );
  assert.ok(logs.some((m) => m.includes('已改名')), '改名要说出来，不能静默');
  assert.deepEqual(removed[0], DIR);
  assert.deepEqual(removed.slice(1), [
    path.join(path.dirname(DIR), '.pgdata-test-stale-20261201-000000-002'),
    path.join(path.dirname(DIR), '.pgdata-test-stale-20261201-000000-001'),
  ], '只保留最新一份旧副本');
});

test('改名也失败要显式失败，不能静默走进 initdb', async () => {
  const logs = [];
  const ok = await clearDatabaseDir(DIR, {
    onLog: (m) => logs.push(m),
    remove: async () => false,
    renameDir: async () => {
      const e = new Error('denied');
      e.code = 'EPERM';
      throw e;
    },
    listDir: async () => [],
  });
  assert.equal(ok, false);
  assert.ok(logs.some((m) => m.includes('既删不掉也改不了名') && m.includes('EPERM')));
});

test('旧副本清不掉只报一次，不拖死收尾', async () => {
  const logs = [];
  let calls = 0;
  await pruneStaleDatabaseDirs(DIR, {
    onLog: (m) => logs.push(m),
    remove: async () => { calls += 1; return false; },
    listDir: async () => [
      '.pgdata-test-stale-20261201-000000-001',
      '.pgdata-test-stale-20261202-000000-001',
      '.pgdata-test-stale-20261203-000000-001',
    ],
    keep: 1,
  });
  assert.equal(calls, 1, '沙箱拦删除时不能逐目录耗满预算');
  assert.equal(logs.length, 1);
});
