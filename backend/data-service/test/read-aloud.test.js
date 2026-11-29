import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { parseChineseReading, parseChineseReadingOrSingle } from '../src/chinese_reading_import.js';
import {
  READ_ALOUD_DAILY_CAP,
  deleteReadAloudLog,
  readAloudMultiplier,
  readReadAloudAudio,
  saveReadAloudLog,
  uploadReadAloudAudio,
} from '../src/routes/read-aloud.js';

/**
 * 朗读打卡判据。
 *
 * ## 阶梯必须两端一致
 *
 * 客户端算一次分、服务端又算一次分，两份常量隔着语言没法共享。
 * 哪一边的倍数悄悄漂移，孩子的积分就会「手机上显示 20、明细里只有 10」，
 * 而且两边都不报错。所以这里直接读 Dart 常量做跨栈比对。
 *
 * ## 反面对照
 *
 * 每一组阶梯都测「差一秒」：179/180、299/300、599/600。
 * 只测命中值的话，把 `>=` 写成 `>` 也能蒙混过关。
 */

test('朗读积分阶梯：命中与差一秒都正确', () => {
  assert.equal(readAloudMultiplier(0), 0);
  assert.equal(readAloudMultiplier(179), 0);
  assert.equal(readAloudMultiplier(180), 1);
  assert.equal(readAloudMultiplier(299), 1);
  assert.equal(readAloudMultiplier(300), 2);
  assert.equal(readAloudMultiplier(599), 2);
  assert.equal(readAloudMultiplier(600), 4);
  assert.equal(readAloudMultiplier(3600), 4);
});

test('跨栈一致：服务端 TIERS 与 Dart kReadAloudTiers 逐字对应', () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const repoRoot = join(here, '..', '..', '..');
  const dart = readFileSync(
    join(repoRoot, 'frontend', 'lib', 'models', 'point_model.dart'),
    'utf8',
  );
  const m = dart.match(/kReadAloudTiers\s*=\s*\[([\s\S]*?)\];/);
  assert.ok(m, 'Dart 侧找不到 kReadAloudTiers');
  const pairs = [...m[1].matchAll(/seconds:\s*(\d+)[,\s]+multiplier:\s*(\d+)/g)]
    .map((x) => [Number(x[1]), Number(x[2])]);
  assert.deepEqual(pairs, [[180, 1], [300, 2], [600, 4]]);
});

test('语文素材解析：任意层级「第 N 课」都能切，层级漂移不漏课', () => {
  const md = `# 语文朗读素材

# 第1课 春

盼望着，盼望着，东风来了。

## 第 2 篇 夏
夏天是热烈的。

### 第3课 秋
秋天来了。`;
  const lessons = parseChineseReading(md);
  assert.equal(lessons.length, 3);
  assert.deepEqual(lessons.map((l) => l.lessonNo), [1, 2, 3]);
  assert.equal(lessons[0].title, '春');
  assert.ok(lessons[0].body.includes('盼望着'));
  assert.ok(lessons[2].charCount > 0);
});

test('语文素材解析：整篇没有课标题时当第 1 课；空文件返回空', () => {
  const single = parseChineseReadingOrSingle('一只小狗在阳光下奔跑。', '我的素材');
  assert.equal(single.length, 1);
  assert.equal(single[0].lessonNo, 1);
  assert.equal(single[0].title, '我的素材');
  assert.deepEqual(parseChineseReadingOrSingle('   ', '空'), []);
});

test('语文素材解析：base64 图不进正文', () => {
  const md = '# 第1课 测试\n![](data:image/png;base64,AAAA)\n正文在这里。';
  const [lesson] = parseChineseReading(md);
  assert.ok(!lesson.body.includes('base64'));
  assert.ok(lesson.body.includes('正文在这里'));
});

// ── 录音存储与鉴权（fake client + fake store，不碰真库）────────────────
//
// ## 这里压的是什么
//
// 1. **跨学生键必须被拒**：客户端能把任意字符串塞进 audioKey，不校验的话
//    一个人可以把别人的 storageKey 写进自己这行 —— 家长端一播就放出
//    别人家孩子的录音，而且全程不报错。
// 2. **读字节只认记录 id**：收 key 等于把「猜别人文件」变成顺序尝试。
// 3. **没有音频与看不到记录要分开**：前者是「这条没录上」，后者是「不给你看」，
//    家长的处置完全不同（前者等孩子重录，后者是权限）。
//
// ⚠️ 假 client 不执行 SQL：它证明不了 RLS 语义，只证明**传下去的参数**对。
//    「家长能不能听到别人孩子的」那一条要用真库量（见 probe 脚本）。

const KEY_OF_STU1 = '20261129/stu_1/abc.m4a';

function makeStore({ bytes = Buffer.from('fake-audio') } = {}) {
  const puts = [];
  const gets = [];
  return {
    ready: true,
    maxBytesByKind: new Map(),
    puts,
    gets,
    async put({ studentId, bytes: data, mimeType }) {
      puts.push({ studentId, mimeType, size: data.length });
      return {
        storageKey: `20261129/${studentId}/abc.m4a`,
        byteSize: data.length,
        mimeType,
        kind: 'audio',
      };
    },
    async get(key) {
      gets.push(key);
      return bytes;
    },
  };
}

function makeFakeClient({
  existingDup = false,
  audioRow = null,
  usedToday = 0,
  insertConflicts = false,
  conflictRow = null,
  deletedRow = null,
} = {}) {
  const queries = [];
  return {
    queries,
    query(sql, params = []) {
      queries.push({ sql, params });
      if (/select coalesce\(sum\(points\)/.test(sql)) {
        return Promise.resolve({ rows: [{ used: usedToday }] });
      }
      if (/select 1 from read_aloud_log where student_id/.test(sql)) {
        return Promise.resolve({ rows: existingDup ? [{ exists: 1 }] : [] });
      }
      if (/insert into read_aloud_log/.test(sql)) {
        if (insertConflicts) return Promise.resolve({ rows: [] });
        return Promise.resolve({
          rows: [{
            id: params[0],
            student_id: params[1],
            subject: params[2],
            material_type: params[3],
            material_id: params[4],
            material_title: params[5],
            duration_sec: params[6],
            audio_path: params[7],
            audio_mime: params[8],
            base_points: params[9],
            points: params[10],
            started_at: params[11],
            submitted_at: '2026-11-29T10:05:00.000Z',
            dedupe_key: params[12],
          }],
        });
      }
      if (/delete from read_aloud_log/.test(sql)) {
        return Promise.resolve({ rows: deletedRow ? [deletedRow] : [] });
      }
      if (/select \* from read_aloud_log where id = \$1 and student_id/.test(sql)) {
        return Promise.resolve({ rows: conflictRow ? [conflictRow] : [] });
      }
      if (/select audio_path, audio_mime from read_aloud_log/.test(sql)) {
        return Promise.resolve({ rows: audioRow ? [audioRow] : [] });
      }
      return Promise.resolve({ rows: [] });
    },
  };
}

function makeCtx({ students = ['stu_1'], store = null, query = {} } = {}) {
  return {
    userId: 'stu_1',
    role: 'student',
    visibleStudents: students,
    students,
    imageStore: store ?? makeStore(),
    query,
    rawBody: Buffer.from('fake-audio'),
  };
}

function saveBody(overrides = {}) {
  return {
    studentId: 'stu_1',
    id: 'ra_1',
    subject: '英语',
    materialType: 'self',
    materialTitle: '自备素材',
    durationSec: 200,
    basePoints: 5,
    startedAt: '2026-11-29T10:00:00.000Z',
    dedupeKey: 'stu_1|20261129|英语|self',
    ...overrides,
  };
}

test('录音键：合法键连同 audio_mime 一起入库', async () => {
  const client = makeFakeClient();
  const r = await saveReadAloudLog(client, makeCtx(), saveBody({
    audioKey: KEY_OF_STU1,
    audioMime: 'audio/mp4',
  }));
  assert.equal(r.saved, true);
  const ins = client.queries.find((q) => /insert into read_aloud_log/.test(q.sql));
  assert.equal(ins.params[7], KEY_OF_STU1);
  assert.equal(ins.params[8], 'audio/mp4');
});

test('录音键：别人的键必须被拒（否则家长会听到别人家孩子）', async () => {
  const client = makeFakeClient();
  await assert.rejects(
    saveReadAloudLog(client, makeCtx(), saveBody({
      audioKey: '20261129/stu_OTHER/abc.m4a',
      audioMime: 'audio/mp4',
    })),
    (e) => /不属于该学生/.test(e.message),
  );
  assert.equal(
    client.queries.some((q) => /insert into read_aloud_log/.test(q.sql)),
    false,
  );
});

test('录音键：设备本地路径不是合法键（不能把手机路径当存储键）', async () => {
  const client = makeFakeClient();
  await assert.rejects(
    saveReadAloudLog(client, makeCtx(), saveBody({
      audioKey: '/data/user/0/cn.easylearn.app.local/files/ra.m4a',
      audioMime: 'audio/mp4',
    })),
    (e) => /不是本服务的存储键/.test(e.message),
  );
});

test('录音键：audio_mime 不是音频就拒（防「上传视频当朗读录音」）', async () => {
  const client = makeFakeClient();
  await assert.rejects(
    saveReadAloudLog(client, makeCtx(), saveBody({
      audioKey: KEY_OF_STU1,
      audioMime: 'video/mp4',
    })),
    (e) => /audioMime 必须是音频/.test(e.message),
  );
});

test('录音键：空串合法 —— 上传失败时记录照常成立', async () => {
  const client = makeFakeClient();
  const r = await saveReadAloudLog(client, makeCtx(), saveBody());
  assert.equal(r.saved, true);
  const ins = client.queries.find((q) => /insert into read_aloud_log/.test(q.sql));
  assert.equal(ins.params[7], '');
  assert.equal(ins.params[8], '');
});

test('读字节：按记录 id + 可见学生集合查，且只读那一行的键', async () => {
  const store = makeStore();
  const client = makeFakeClient({
    audioRow: { audio_path: KEY_OF_STU1, audio_mime: 'audio/mp4' },
  });
  const res = await readReadAloudAudio(
    client,
    makeCtx({ students: ['stu_1', 'stu_2'], store }),
    { id: 'ra_1' },
  );
  assert.equal(res.status, 200);
  assert.equal(res.headers['content-type'], 'audio/mp4');
  // 参数化查询：id 与可见集合都下推给数据库，不在 JS 里筛。
  assert.deepEqual(client.queries[0].params, ['ra_1', ['stu_1', 'stu_2']]);
  assert.deepEqual(store.gets, [KEY_OF_STU1]);
});

test('读字节：没有录音时说「没有录音」，不是「记录不存在」，且不去读盘', async () => {
  const store = makeStore();
  const client = makeFakeClient({
    audioRow: { audio_path: '', audio_mime: '' },
  });
  await assert.rejects(
    readReadAloudAudio(client, makeCtx({ store }), { id: 'ra_1' }),
    (e) => /没有上传录音/.test(e.message),
  );
  assert.deepEqual(store.gets, []);
});

test('读字节：不在可见范围的行当不存在（家长看不到别人孩子）', async () => {
  const store = makeStore();
  const client = makeFakeClient({ audioRow: null });
  await assert.rejects(
    readReadAloudAudio(client, makeCtx({ store }), { id: 'ra_other' }),
    (e) => /不在你的可见范围内/.test(e.message),
  );
  assert.deepEqual(store.gets, []);
});

test('上传：非音频直接被拒，且不落盘', async () => {
  const store = makeStore();
  await assert.rejects(
    uploadReadAloudAudio(
      makeFakeClient(),
      makeCtx({
        store,
        query: { studentId: 'stu_1', mimeType: 'video/mp4' },
      }),
    ),
    (e) => /只接受音频/.test(e.message),
  );
  assert.equal(store.puts.length, 0);
});

test('上传：合法音频落盘并回 storageKey', async () => {
  const store = makeStore();
  const r = await uploadReadAloudAudio(
    makeFakeClient(),
    makeCtx({
      store,
      query: { studentId: 'stu_1', mimeType: 'audio/mp4' },
    }),
  );
  assert.equal(r.storageKey, KEY_OF_STU1);
  assert.equal(store.puts.length, 1);
  assert.equal(store.puts[0].mimeType, 'audio/mp4');
  assert.equal(store.puts[0].studentId, 'stu_1');
});

test('上传：没配存储时如实报「未配置」，不是 500', async () => {
  await assert.rejects(
    uploadReadAloudAudio(
      makeFakeClient(),
      makeCtx({
        store: { ready: false },
        query: { studentId: 'stu_1', mimeType: 'audio/mp4' },
      }),
    ),
    (e) => /未配置照片存储/.test(e.message),
  );
});

// ── 多条记录 / 每日封顶 / 删除 ─────────────────────────────────
//
// 这一组压的是真实发生过的那条缺陷：孩子重读同一篇时，第二条被唯一约束
// 挡掉，界面上表现为「重新朗读永远只有第一条记录」。
// 放宽之后必须同时有封顶，否则反复读 10 分钟就能刷分。

test('迁移 035 撤掉唯一约束（不撤的话第二条仍会被数据库静默挡掉）', () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const repoRoot = join(here, '..', '..', '..');
  const sql = readFileSync(
    join(repoRoot, 'db', 'migrations', '035_read_aloud_multi.sql'),
    'utf8',
  );
  assert.match(
    sql,
    /DROP CONSTRAINT IF EXISTS read_aloud_log_student_id_dedupe_key_key/,
  );
});

test('同一天同一篇：两次提交各自入库，不再互相挡', async () => {
  const client = makeFakeClient();
  const ctx = makeCtx();
  const first = await saveReadAloudLog(client, ctx, saveBody({
    id: 'ra_1',
    dedupeKey: 'stu_1|20261129|英语|self|1000',
  }));
  const second = await saveReadAloudLog(client, ctx, saveBody({
    id: 'ra_2',
    dedupeKey: 'stu_1|20261129|英语|self|1030',
  }));
  assert.equal(first.saved, true);
  assert.equal(second.saved, true);
  assert.equal(
    client.queries.filter((q) => /insert into read_aloud_log/.test(q.sql)).length,
    2,
  );
});

test('同一次提交重复到达：按主键幂等，回已有那行的分', async () => {
  const client = makeFakeClient({
    insertConflicts: true,
    conflictRow: { id: 'ra_1', points: 7 },
  });
  const r = await saveReadAloudLog(client, makeCtx(), saveBody({ id: 'ra_1' }));
  assert.equal(r.saved, true);
  assert.equal(r.duplicated, true);
  // 关键：不是本地算出来的 20，而是已经入账的 7 —— 否则界面显示 +20、账本只有 +7。
  assert.equal(r.points, 7);
});

test('每日封顶：已发 25 分时本次只补到上限', async () => {
  const client = makeFakeClient({ usedToday: 25 });
  const r = await saveReadAloudLog(client, makeCtx(), saveBody({
    durationSec: 600, // 10 分钟 × 4 倍 = 20 分
    basePoints: 5,
  }));
  assert.equal(r.points, READ_ALOUD_DAILY_CAP - 25);
});

test('每日封顶：已经满了就 0 分，但记录照存', async () => {
  const client = makeFakeClient({ usedToday: READ_ALOUD_DAILY_CAP });
  const r = await saveReadAloudLog(client, makeCtx(), saveBody());
  assert.equal(r.saved, true);
  assert.equal(r.points, 0);
  assert.equal(
    client.queries.some((q) => /insert into read_aloud_log/.test(q.sql)),
    true,
  );
});

test('跨栈一致：服务端每日上限与 Dart kReadAloudDailyCap 相同', () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const repoRoot = join(here, '..', '..', '..');
  const dart = readFileSync(
    join(repoRoot, 'frontend', 'lib', 'models', 'point_model.dart'),
    'utf8',
  );
  const m = dart.match(/kReadAloudDailyCap\s*=\s*(\d+)/);
  assert.ok(m, 'Dart 侧找不到 kReadAloudDailyCap');
  assert.equal(Number(m[1]), READ_ALOUD_DAILY_CAP);
});

test('删除：只删可见集合里的那一行', async () => {
  const client = makeFakeClient({ deletedRow: { id: 'ra_1', student_id: 'stu_1' } });
  const r = await deleteReadAloudLog(
    client,
    makeCtx({ students: ['stu_1'] }),
    { id: 'ra_1' },
  );
  assert.equal(r.deleted, true);
  // 条件必须下推给数据库：id + 可见学生集合，不在 JS 里先查再删。
  assert.deepEqual(client.queries[0].params, ['ra_1', ['stu_1']]);
});

test('删除：别人的记录当不存在（不泄露它存在过）', async () => {
  const client = makeFakeClient({ deletedRow: null });
  await assert.rejects(
    deleteReadAloudLog(client, makeCtx({ students: ['stu_1'] }), { id: 'ra_other' }),
    (e) => /不在你的可见范围内/.test(e.message),
  );
});
