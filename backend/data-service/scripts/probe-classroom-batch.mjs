#!/usr/bin/env node
/**
 * 班级作业「批量发布」真 HTTP 冒烟（2026-12-03 事故判据）。
 *
 * 单测用真库但走 `app()` 进程内调用，静态契约只扫源码；两者都证明不了
 * **watchdog 拉起的那个进程**加载的是新路由。这个探针从登录一路走 HTTP，
 * 复现事故路径：先单独发一份 → 再「默认全选」发整批 → 看同学收件箱。
 *
 * 旧实现的症状：第二次发布 HTTP 200 / duplicated=true，没有新分享、没有回执，
 * 同学收件箱空空如也。此处直接断言 duplicated=false / itemCount=2 / 收件箱两件。
 *
 * 2026-12-04 追加第 6 项：members 真 HTTP 回传性别。花名册底色全灰那次，
 * 库里有性别、单测也绿，但 watchdog 拉起的是旧进程（无 gender 字段）——
 * 只有打真 HTTP 才能证明「跑着的这份代码」真的把性别送到了客户端。
 *
 * 自带清理：只碰 19900000101~103 三个冒烟账号，结束即删（含其作业）。
 *
 * ## 用法
 *
 *   node scripts/probe-classroom-batch.mjs --env-file "D:/easy_learn_home/config/local.env"
 *   PROBE_BASE=http://8.148.205.208:13390 node scripts/probe-classroom-batch.mjs ...
 */
import assert from 'node:assert/strict';
import pg from 'pg';

import { cloudHost, loadEnv, valueOf } from './lib/env-file.mjs';

const BASE = (process.env.PROBE_BASE ?? 'http://127.0.0.1:8788').replace(/\/+$/, '');
const PASS = 'smoke123456';
const PHONES = ['19900000101', '19900000102', '19900000103'];
const [TEACHER, SENDER, PEER] = PHONES;

const args = process.argv.slice(2);
const { env } = loadEnv(valueOf(args, '--env-file'));
const dbConfig = {
  host: cloudHost(env),
  port: Number(env.PGPORT ?? 5432),
  database: env.PGDATABASE ?? 'easy_learn',
  user: env.PG_OPS_USER || env.PGUSER,
  password: (env.PG_OPS_USER ? env.PG_OPS_PASSWORD : env.PGPASSWORD) ?? env.PGPASSWORD,
  ...(env.PGSSLMODE === 'require' ? { ssl: { rejectUnauthorized: false } } : {}),
};

async function call(method, path, { token, body } = {}) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      ...(body ? { 'Content-Type': 'application/json' } : {}),
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const json = await res.json().catch(() => null);
  if (!res.ok || json?.ok === false) {
    throw new Error(`${method} ${path} → HTTP ${res.status} ${json?.error?.code ?? ''} ${json?.error?.message ?? ''}`);
  }
  return json?.data;
}

async function clean(pool) {
  await pool.query(
    `delete from homework where student_id in
       (select id from app_user where phone = any($1::text[]))`,
    [PHONES],
  );
  await pool.query('delete from app_user where phone = any($1::text[])', [PHONES]);
}

async function register(phone, role, name) {
  return call('POST', '/auth/register', {
    body: {
      phone, password: PASS, role, name,
      ...(role === 'teacher' ? { subject: '数学' } : {}),
    },
  });
}

async function main() {
  console.log('═══════════════════════════════════════════════════════════════');
  console.log('  班级作业批量发布 · 真 HTTP 冒烟');
  console.log(`  服务：${BASE}\n`);

  const pool = new pg.Pool({ ...dbConfig, max: 2 });
  try {
    await clean(pool);
    const teacher = await register(TEACHER, 'teacher', '冒烟班主任');
    const sender = await register(SENDER, 'student', '冒烟发布者');
    const peer = await register(PEER, 'student', '冒烟接收者');

    const room = (await call('POST', '/data/classroom', {
      token: teacher.token,
      body: { name: '冒烟班', schoolCode: 'CS', classNo: '991001' },
    })).classroom;
    for (const who of [sender, peer]) {
      await call('POST', '/data/classroom/apply', {
        token: who.token, body: { code: room.code },
      });
    }

    // 花名册性别底色（2026-12-04 全灰事故）：单测/静态契约证明不了
    // **watchdog 拉起的那个进程**加载了带 gender 的新路由。旧进程在跑时
    // members 200 但 gender 恒为空，客户端全部落中性灰且不报错。
    // 真 HTTP 取一次，断言规范性别词真的打到手机上要用的人面前。
    await pool.query('update app_user set gender = $1 where id = $2', ['女', sender.user.id]);
    const members = await call(
      'GET', `/data/classroom/members?classroomId=${encodeURIComponent(room.id)}`,
      { token: teacher.token },
    );
    const mine = members.items.find((x) => x.studentId === sender.user.id);
    assert.equal(mine?.gender, '女',
      '运行中的服务必须回传 gender，否则花名册整屏中性灰');
    console.log('  ✓ 花名册性别：运行中的服务确实回传规范性别词');

    const make = async (title) => (await call('POST', '/data/homework', {
      token: sender.token,
      body: {
        studentId: sender.user.id, title, subject: '数学',
        dueAt: new Date().toISOString(),
      },
    })).item.id;

    // 事故前置条件：这份曾经单独发过。
    const oldOne = await make('冒烟-先单独发');
    const single = await call('POST', '/data/classroom/share', {
      token: sender.token, body: { classroomId: room.id, homeworkId: oldOne },
    });
    assert.equal(single.duplicated, false);

    const fresh1 = await make('冒烟-全选一');
    const fresh2 = await make('冒烟-全选二');
    const batch = await call('POST', '/data/classroom/share', {
      token: sender.token,
      body: { classroomId: room.id, homeworkIds: [oldOne, fresh1, fresh2] },
    });
    assert.equal(batch.duplicated, false, '批里有一份发过，不能把整批吞掉');
    assert.equal(batch.itemCount, 2, '只报真正发出去的份数');
    assert.equal(batch.skippedCount, 1, '已发过的那份要如实报出来');
    assert.ok(batch.recipients >= 1, '同学必须拿到新回执');
    console.log(`  ✓ 批量发布：发出 ${batch.itemCount} 份，跳过 ${batch.skippedCount} 份，`
      + `回执 ${batch.recipients} 条`);

    const inbox = await call('GET', '/data/classroom/inbox?status=pending', {
      token: peer.token,
    });
    const row = inbox.items.find((x) => x.shareId === batch.share.id);
    assert.ok(row, '同学收件箱必须出现这条批量分享');
    assert.deepEqual(
      [...row.homeworkItems.map((x) => x.homeworkId)].sort(),
      [fresh1, fresh2].sort(),
    );
    console.log(`  ✓ 同学收到：${row.homeworkItems.map((x) => x.title).join('、')}`);

    const accepted = await call('POST', '/data/classroom/inbox/respond', {
      token: peer.token, body: { receiptId: row.receiptId, action: 'accepted' },
    });
    assert.equal(accepted.homeworks.length, 2, '点一次要收下两份');
    console.log('  ✓ 一次接受收下全部两份');

    const sent = await call('GET', '/data/classroom/share/sent', { token: sender.token });
    const sentRow = sent.items.find((x) => x.id === batch.share.id);
    assert.equal(sentRow.homeworkItems.length, 2,
      '发件箱要带出整批作业项，客户端才知道哪些已发过');
    console.log('  ✓ 发件箱带出整批作业项');

    console.log('\n[probe] ✅ 6 项通过');
  } finally {
    await clean(pool).catch((e) => console.error('  ⚠️ 清理失败：', e.message));
    await pool.end();
  }
}

main().catch((e) => {
  console.error('\n[probe] ❌ 失败：', e.message);
  process.exitCode = 1;
});
