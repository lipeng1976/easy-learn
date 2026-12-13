import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { READING_MIN_SECONDS, listLogs, readLesson } from '../src/routes/reading.js';

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, '..', '..', '..');

/**
 * 英文阅读打卡积分的判据。
 *
 * ## 压的是什么
 *
 * 「读满 5 分钟 = 一次有效阅读」和「这一篇加几分」都是**写错了不报错、
 * 只表现为分不对**的东西。所以这里直接驱动 `readLesson` 的假 client，
 * 看服务端插进 `reading_log` 的 `duration_sec` / `points`，以及回给客户端
 * 的 `logId`（防重键的锚点），而不是只看返回值长得像不像。
 *
 * ⚠️ 假 client 不执行 SQL：它证明不了 RLS 与唯一约束，只证明**传下去的参数**
 *    与**回传的形状**对。真库口径见 `docs/` 与端到端探针。
 */

function makeCtx() {
  const students = ['stu_1'];
  return {
    role: 'student',
    userId: 'stu_1',
    students,
    visibleStudents: students,
  };
}

/** 假 client：insert 时把新行真的加进内存表，最终回查拿到的是本次插入的值。 */
function makeFakeClient({ status = 'active', readNos = [], totalLessons = 5 } = {}) {
  const rows = readNos.map((n) => ({ lesson_no: n, id: `rg_${n}`, points: 0 }));
  const queries = [];
  const taskRow = {
    id: 'rt_1',
    student_id: 'stu_1',
    book_id: 'rb_1',
    book_title: '英语读本',
    total_lessons: totalLessons,
    daily_target: 1,
    status,
  };
  return {
    rows,
    queries,
    async query(sql, params = []) {
      queries.push({ sql, params });
      const s = sql.trim();
      if (s.startsWith('select t.*, b.title')) return { rows: [taskRow], rowCount: 1 };
      if (s.startsWith('insert into reading_log')) {
        const row = {
          lesson_no: params[4],
          id: `rg_${params[4]}`,
          duration_sec: params[6],
          points: params[7],
        };
        rows.push(row);
        return { rows: [row], rowCount: 1 };
      }
      if (s.startsWith('update reading_task')) return { rows: [], rowCount: 1 };
      if (s.startsWith('select lesson_no, id, points from reading_log')) {
        return { rows: [...rows], rowCount: rows.length };
      }
      if (s.startsWith('select lesson_no from reading_log')) {
        return { rows: rows.map((r) => ({ lesson_no: r.lesson_no })), rowCount: rows.length };
      }
      return { rows: [], rowCount: 0 };
    },
  };
}

function body(overrides = {}) {
  return {
    taskId: 'rt_1',
    lessonNo: 1,
    day: '2026-12-12',
    durationSec: READING_MIN_SECONDS,
    basePoints: 5,
    ...overrides,
  };
}

const insertOf = (client) =>
  client.queries.find((q) => q.sql.includes('insert into reading_log'));

test('读满 5 分钟：服务端复算积分，回传 logId 与门槛', async () => {
  const client = makeFakeClient();
  const r = await readLesson(client, makeCtx(), body());

  assert.equal(r.logId, 'rg_1');
  assert.equal(r.points, 5);
  assert.equal(r.minimumSec, 300);
  assert.equal(insertOf(client).params[6], 300, '时长要落到 reading_log');
  assert.equal(insertOf(client).params[7], 5);
});

test('差一秒不算一次有效阅读：记录照存，但 0 分', async () => {
  const client = makeFakeClient();
  const r = await readLesson(client, makeCtx(), body({ durationSec: 299 }));

  assert.equal(r.points, 0);
  assert.equal(r.logId, 'rg_1', '门槛没到也要回 id，界面才知道这行存下了');
  assert.equal(insertOf(client).params[7], 0);
});

test('分值按家长配置的基础分走，客户端算好的分一概不认', async () => {
  const client = makeFakeClient();
  const r = await readLesson(client, makeCtx(), body({ basePoints: 8, points: 999 }));

  assert.equal(r.points, 8);
  assert.equal(insertOf(client).params[7], 8);
});

test('家长把分值关成 0：不发分但阅读照常完成', async () => {
  const client = makeFakeClient();
  const r = await readLesson(client, makeCtx(), body({ basePoints: 0 }));

  assert.equal(r.points, 0);
  assert.equal(r.logId, 'rg_1');
});

test('basePoints / durationSec 越界必须响亮失败', async () => {
  await assert.rejects(
    readLesson(makeFakeClient(), makeCtx(), body({ basePoints: 101 })),
    /basePoints 超出合理范围/,
  );
  await assert.rejects(
    readLesson(makeFakeClient(), makeCtx(), body({ durationSec: 5 * 3600 })),
    /durationSec 超出合理范围/,
  );
});

test('重复打卡：不插入、回同一 logId 与那一行的分（重试不重复记账）', async () => {
  const client = makeFakeClient({ readNos: [1] });
  client.rows[0].points = 5;
  const r = await readLesson(client, makeCtx(), body());

  assert.equal(r.already, true);
  assert.equal(r.logId, 'rg_1');
  assert.equal(r.points, 5);
  assert.equal(insertOf(client), undefined, '已经读过的一课不能再插一行');
});

test('任务已结束：如实回状态，不再发分', async () => {
  const r = await readLesson(makeFakeClient({ status: 'done' }), makeCtx(), body());

  assert.equal(r.already, true);
  assert.equal(r.logId, '');
  assert.equal(r.points, 0);
});

test('打卡记录回传时长与积分（家长/学生能看见「读了多久、加了几分」）', async () => {
  const row = {
    id: 'rg_1', task_id: 'rt_1', book_id: 'rb_1', lesson_no: 1,
    day: '2026-12-12', read_at: '2026-12-12T06:00:00Z',
    duration_sec: 312, points: 5,
    book_title: '英语读本', lesson_title: 'Lesson 1', lesson_title_zh: '第一课',
  };
  const client = {
    async query(sql) {
      if (sql.includes('select count(*)')) return { rows: [{ total: 1 }], rowCount: 1 };
      return { rows: [row], rowCount: 1 };
    },
  };
  const r = await listLogs(client, makeCtx(), { studentId: 'stu_1' });

  assert.equal(r.total, 1);
  assert.equal(r.logs[0].durationSec, 312);
  assert.equal(r.logs[0].points, 5);
});

test('跨栈一致：Dart 的 5 分钟门槛与阅读积分动作都钉在同一口径上', () => {
  const controller = readFileSync(
    join(repoRoot, 'frontend', 'lib', 'controllers', 'reading_controller.dart'), 'utf8',
  );
  const m = controller.match(/readingMinimumSec\s*=\s*(\d+)/);
  assert.ok(m, 'Dart 侧找不到 readingMinimumSec');
  assert.equal(Number(m[1]), READING_MIN_SECONDS);

  const model = readFileSync(
    join(repoRoot, 'frontend', 'lib', 'models', 'point_model.dart'), 'utf8',
  );
  assert.match(model, /case PointAction\.readingCompleted:\s*return 5;/);
  assert.match(model, /seconds:\s*60,\s*multiplier:\s*1/, '朗读最低档必须是 1 分钟');
});
