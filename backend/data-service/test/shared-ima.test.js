import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  GRADE_OPTIONS,
  GRADE_TERM_DIRS,
  SHARED_TEXTBOOK_ROOT,
  TERM_OPTIONS,
  canonicalGrade,
  parseGradeTermDir,
  sharedConfig,
  sharedReader,
} from '../src/shared_ima.js';
import { importTextbook, listSharedBooks } from '../src/routes/textbook.js';
import { IMA_MEDIA_TYPE_FOLDER, IMA_MEDIA_TYPE_MARKDOWN } from '../src/ima_openapi.js';

/**
 * 公共 ima（教材 / 词表的系统级来源）。
 *
 * ## 这一组盯的是什么
 *
 * ① **目录名只认白名单**：`初一上` 命中、`七年级上册` 不命中。猜错年级的后果
 *    是把七上的题配给初二，而界面上完全看不出异常 —— 所以宁可「不出现」。
 * ② **年级来自学生档案**，不是请求参数。公共库不带 student_id，一旦让客户端
 *    指定年级，改一个数字就能把高三的书挂到一年级孩子名下。
 * ③ **年级学期来自目录**，导入时请求体里的 grade/term 必须被覆盖。
 * ④ **缺配置不是错误**：没配 `IMA_SHARED_*` 时列表 2xx + reason，不是 500。
 * ⑤ 公共根与私有根不同树，`教材/数学` 永远不会出现在公共列表里。
 */

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = join(HERE, '..', '..', '..');

const MD = `# 人教版七年级上册 数学

## 第1章 有理数 | p1
考点：正数、负数、数轴
`;

// ── 假 ima：一棵固定的目录树 ───────────────────────────────────
//
// key = folder_id，value = 该目录下的条目。根目录的 key 是空串。
// `findFolderByPath` 用 `title.includes(name)` 找，所以标题按真实写法给。

function folder(mediaId, title) {
  return { media_id: mediaId, title, media_type: IMA_MEDIA_TYPE_FOLDER };
}

function md(mediaId, title) {
  return { media_id: mediaId, title, media_type: IMA_MEDIA_TYPE_MARKDOWN };
}

const TREE = {
  '': [
    folder('f_root', '公共教材'),
    folder('f_teach', '教学资料'),
    // 自造目录名：必须被忽略，不能被当成某个年级
    folder('f_bad', '七年级上册'),
  ],
  f_root: [
    folder('f_g7a', '初一上'),
    folder('f_g7b', '初一下'),
    folder('f_g12a', '高三上'),
    // 学科名不合法（不在 SUBJECTS 里）→ 不会命中
    folder('f_en', '英语'),
  ],
  f_g7a: [folder('f_g7a_math', '数学'), folder('f_g7a_yw', '语文')],
  f_g7a_math: [md('m1', '人教版七上数学.md'), md('m2', '北师大七上数学.md'), folder('f_sub', '子目录')],
  // 原始全文（NN_ 前缀）：ima 删不掉，只能从列表里挡住。放在语文不影响数学那组断言。
  f_g7a_yw: [md('m3', '人教版七上语文.md'), md('m_raw', '02_语文_七年级上册_统编版.md')],
  f_g7b: [folder('f_g7b_math', '数学')],
  f_g7b_math: [md('m4', '人教版七下数学.md')],
  f_g12a: [folder('f_g12a_math', '数学')],
  f_g12a_math: [md('m9', '人教版高三上数学.md')],
  f_en: [folder('f_en_a', '英语A')],
  // 私有树：公共扫描不应该走到这里
  f_teach: [folder('f_teach_tb', '教材')],
  f_teach_tb: [folder('f_teach_math', '数学')],
  f_teach_math: [md('p1', '家长自己传的数学.md')],
};

function makeImaFetch(tree = TREE) {
  return async (url, init = {}) => {
    if (String(url).includes('/openapi/wiki/v1/get_knowledge_list')) {
      const body = JSON.parse(init.body ?? '{}');
      const list = tree[body.folder_id ?? ''] ?? [];
      return {
        ok: true,
        status: 200,
        text: async () => JSON.stringify({ code: 0, data: { knowledge_list: list, is_end: true } }),
      };
    }
    if (String(url).includes('/openapi/wiki/v1/get_media_info')) {
      return {
        ok: true,
        status: 200,
        text: async () => JSON.stringify({
          code: 0,
          data: { url_info: { url: 'https://cos.example.com/book.md', headers: { 'X-IMA-Sig': 'x' } } },
        }),
      };
    }
    // 签名 URL 的下载
    return {
      ok: true,
      status: 200,
      headers: { get: () => null },
      arrayBuffer: async () => Buffer.from(MD, 'utf8'),
    };
  };
}

// ── 假 client：只认本测试需要的几条 SQL ────────────────────────

function makeClient({ grade = '初一', term = '上', existingBookId = null } = {}) {
  const queries = [];
  return {
    queries,
    query(sql, params = []) {
      queries.push({ sql, params });
      // ⚠️ 顺序重要：先匹配更具体的，否则 `select ... from subject_book`
      // 会被后面的宽匹配吃掉，测的就成了另一条 SQL。
      if (/select grade, term from app_user/.test(sql)) {
        return Promise.resolve({ rows: [{ grade, term }], rowCount: 1 });
      }
      if (/select id from subject_book where student_id = \$1 and source_media_id = \$2/.test(sql)) {
        return Promise.resolve({
          rows: existingBookId ? [{ id: existingBookId }] : [],
          rowCount: existingBookId ? 1 : 0,
        });
      }
      if (/from subject_book\s+where student_id = \$1 and subject = \$2/.test(sql)) {
        return Promise.resolve({ rows: [], rowCount: 0 });
      }
      if (/insert into subject_book/.test(sql)) {
        return Promise.resolve({ rows: [], rowCount: 1 });
      }
      if (/update subject_book/.test(sql)) {
        return Promise.resolve({ rows: [], rowCount: 1 });
      }
      if (/delete from subject_unit where book_id/.test(sql)) {
        return Promise.resolve({ rows: [], rowCount: 0 });
      }
      if (/insert into subject_unit/.test(sql)) {
        return Promise.resolve({ rows: [], rowCount: 1 });
      }
      if (/select \* from subject_book where id = \$1/.test(sql)) {
        return Promise.resolve({
          rows: [{
            id: params[0],
            student_id: 'stu_1',
            subject: '数学',
            title: '人教版七上数学',
            source: 'shared_ima',
            source_media_id: 'm1',
            unit_count: 1,
            grade: '初一',
            term: '上',
          }],
          rowCount: 1,
        });
      }
      return Promise.resolve({ rows: [], rowCount: 0 });
    },
  };
}

function makeCtx() {
  return {
    role: 'parent',
    userId: 'parent_1',
    visibleStudents: ['stu_1'],
    students: ['stu_1'],
    fetchImpl: makeImaFetch(),
  };
}

async function withSharedEnv(fn) {
  const saved = {
    IMA_SHARED_CLIENTID: process.env.IMA_SHARED_CLIENTID,
    IMA_SHARED_APIKEY: process.env.IMA_SHARED_APIKEY,
    IMA_SHARED_KB_ID: process.env.IMA_SHARED_KB_ID,
  };
  process.env.IMA_SHARED_CLIENTID = 'cid';
  process.env.IMA_SHARED_APIKEY = 'key';
  process.env.IMA_SHARED_KB_ID = 'kb_shared';
  try {
    // ⚠️ 必须 await：回调是 async，不 await 的话 finally 会在请求还没跑完时
    // 就把 env 还原 —— 测试会变成「时绿时红」且看不出原因。
    return await fn();
  } finally {
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  }
}

/** 清掉三个公共库键，跑完恢复。 */
async function withoutSharedEnv(fn) {
  const saved = {
    IMA_SHARED_CLIENTID: process.env.IMA_SHARED_CLIENTID,
    IMA_SHARED_APIKEY: process.env.IMA_SHARED_APIKEY,
    IMA_SHARED_KB_ID: process.env.IMA_SHARED_KB_ID,
  };
  delete process.env.IMA_SHARED_CLIENTID;
  delete process.env.IMA_SHARED_APIKEY;
  delete process.env.IMA_SHARED_KB_ID;
  try {
    return await fn();
  } finally {
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  }
}

// ── 目录白名单 ─────────────────────────────────────────────────

test('目录名：24 个规范值全命中，一个不多一个不少', () => {
  assert.equal(GRADE_TERM_DIRS.size, GRADE_OPTIONS.length * TERM_OPTIONS.length);
  assert.equal(GRADE_TERM_DIRS.size, 24);
  assert.deepEqual(parseGradeTermDir('初一上'), { grade: '初一', term: '上' });
  assert.deepEqual(parseGradeTermDir('高三下'), { grade: '高三', term: '下' });
  assert.deepEqual(parseGradeTermDir('  一年级上  '), { grade: '一年级', term: '上' });
});

test('目录名：自造写法一律不认（宁可不出现在列表里，也不猜）', () => {
  for (const bad of ['七年级上册', '7上', '初一', '初一上学期', '2026秋', '', '  ', '高一上上']) {
    assert.equal(parseGradeTermDir(bad), null, `「${bad}」不该被认成合法目录`);
  }
});

test('跨栈：年级 / 学期的规范词与 Dart 侧逐字一致', () => {
  const dart = readFileSync(
    join(REPO_ROOT, 'frontend', 'lib', 'constants', 'grades.dart'),
    'utf8',
  );
  const grades = dart.match(/const List<String> kGradeOptions = <String>\[([\s\S]*?)\];/);
  const terms = dart.match(/const List<String> kTermOptions = <String>\[([\s\S]*?)\];/);
  assert.ok(grades && terms, 'Dart 侧找不到 kGradeOptions / kTermOptions');
  const pick = (block) => [...block.matchAll(/'([^']+)'/g)].map((m) => m[1]);
  assert.deepEqual(pick(grades[1]), GRADE_OPTIONS);
  assert.deepEqual(pick(terms[1]), TERM_OPTIONS);
});

test('档案年级归一：`七年级` 与 `初一` 是同一个年级', () => {
  assert.equal(canonicalGrade('七年级'), '初一');
  assert.equal(canonicalGrade('初一'), '初一');
  assert.equal(canonicalGrade(''), '');
});

// ── 配置 ───────────────────────────────────────────────────────

test('缺配置：不抛错，缺哪个键说得出来', () => {
  const cfg = sharedConfig({});
  assert.equal(cfg.configured, false);
  assert.deepEqual(cfg.missing, [
    'IMA_SHARED_CLIENTID',
    'IMA_SHARED_APIKEY',
    'IMA_SHARED_KB_ID',
  ]);
  assert.equal(sharedReader({ fetchImpl: async () => {} }, {}), null);
});

test('齐配置：reader 与私有 reader 同构（能被 findFolderByPath 直接用）', () => {
  const reader = sharedReader({ fetchImpl: 'F' }, {
    IMA_SHARED_CLIENTID: ' cid ',
    IMA_SHARED_APIKEY: 'key',
    IMA_SHARED_KB_ID: 'kb',
  });
  assert.deepEqual(
    { clientId: reader.clientId, apiKey: reader.apiKey, kbId: reader.kbId, fetchImpl: reader.fetchImpl },
    { clientId: 'cid', apiKey: 'key', kbId: 'kb', fetchImpl: 'F' },
    '前导空格要 trim —— 从 env 手抄最容易带上',
  );
});

// ── 列表 ───────────────────────────────────────────────────────

test('列表：只回该生年级、该学科、该学期的书（上册不带出下册）', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedBooks(makeClient(), makeCtx(), { studentId: 'stu_1', subject: '数学' });
    assert.equal(r.configured, true);
    assert.equal(r.grade, '初一');
    assert.equal(r.term, '上');
    assert.equal(r.termFiltered, true, '档案填了学期，就该按学期过滤');
    const ids = r.books.map((b) => b.mediaId).sort();
    // ⚠️ m4 是 `初一下/数学/人教版七下数学.md`：档案是「初一上」时它**不该出现**。
    //    2026-11-30 之前这里只比年级，家长在「初一上」里同时看到上下册。
    assert.deepEqual(ids, ['m1', 'm2'], '初一上只回上册，下册不能混进来');
  });
});

test('列表：档案没填学期 → 上下册都列出，且 termFiltered=false（不能变成空书架）', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedBooks(
      makeClient({ term: '' }),
      makeCtx(),
      { studentId: 'stu_1', subject: '数学' },
    );
    assert.equal(r.term, '');
    assert.equal(r.termFiltered, false, '没填学期要如实告诉客户端，不能假装过滤过');
    // 线上多数孩子档案里学期是空的（本机 7 个里 6 个空）。硬过滤等于一本书都没有，
    // 家长看到的是「配置好了公共库却说没有教材」—— 所以这里必须仍然列出来。
    assert.deepEqual(r.books.map((b) => b.mediaId).sort(), ['m1', 'm2', 'm4']);
  });
});

test('列表：带 NN_ 前缀的原始全文不出现（ima 删不掉，只能挡住）', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedBooks(makeClient(), makeCtx(), { studentId: 'stu_1', subject: '语文' });
    assert.deepEqual(r.books.map((b) => b.mediaId), ['m3'], '骨架在、全文不在');
  });
});

test('导入：原始全文的 mediaId → 400，且不写库（挡列表必须同时挡接口）', async () => {
  await withSharedEnv(async () => {
    const client = makeClient();
    await assert.rejects(
      importTextbook(client, makeCtx(), {
        studentId: 'stu_1', subject: '语文', mediaId: 'm_raw', source: 'shared',
      }),
      (e) => e.status === 400 && /不在公共教材库/.test(e.message),
    );
    assert.equal(client.queries.some((q) => /insert into subject_book/.test(q.sql)), false);
  });
});

test('列表：档案写「七年级」也能取到初一的书（归一后比对）', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedBooks(
      makeClient({ grade: '七年级' }),
      makeCtx(),
      { studentId: 'stu_1', subject: '数学' },
    );
    assert.equal(r.grade, '初一');
    assert.equal(r.books.length, 2);
  });
});

test('列表：自造的「七年级上册」目录被忽略，不会混进初一', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedBooks(makeClient(), makeCtx(), { studentId: 'stu_1', subject: '数学' });
    assert.equal(
      r.books.some((b) => b.fileName.includes('七年级上册')),
      false,
    );
  });
});

test('列表：没填年级 → grade_missing，不是「没有教材」', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedBooks(
      makeClient({ grade: '' }),
      makeCtx(),
      { studentId: 'stu_1', subject: '数学' },
    );
    assert.equal(r.configured, true);
    assert.equal(r.reason, 'grade_missing');
    assert.deepEqual(r.books, []);
  });
});

test('列表：缺公共库配置 → 2xx + shared_ima_unavailable，不抛', async () => {
  await withoutSharedEnv(async () => {
    const r = await listSharedBooks(makeClient(), makeCtx(), { studentId: 'stu_1', subject: '数学' });
    assert.equal(r.configured, false);
    assert.equal(r.reason, 'shared_ima_unavailable');
    assert.deepEqual(r.missing, [
      'IMA_SHARED_CLIENTID',
      'IMA_SHARED_APIKEY',
      'IMA_SHARED_KB_ID',
    ]);
  });
});

test('公共与私有是两棵树：公共扫描走不到 `教学资料/教材`', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedBooks(makeClient(), makeCtx(), { studentId: 'stu_1', subject: '数学' });
    assert.equal(r.books.some((b) => b.mediaId === 'p1'), false);
    assert.equal(SHARED_TEXTBOOK_ROOT.join('/'), '公共教材');
  });
});

// ── 导入 ───────────────────────────────────────────────────────

test('导入：年级学期取目录，请求体传「高三」也覆盖不掉', async () => {
  await withSharedEnv(async () => {
    const client = makeClient({ grade: '初一' });
    await importTextbook(client, makeCtx(), {
      studentId: 'stu_1',
      subject: '数学',
      mediaId: 'm1',
      source: 'shared',
      grade: '高三',
      term: '下',
    });
    const insert = client.queries.find((q) => /insert into subject_book/.test(q.sql));
    assert.ok(insert, '应该写入了 subject_book');
    // 参数顺序：id, studentId, subject, title, source, mediaId, path, unitCount, grade, term
    assert.equal(insert.params[4], 'shared_ima', '来源要标出来，否则分不清这本从哪来');
    assert.equal(insert.params[8], '初一', '年级必须来自目录');
    assert.equal(insert.params[9], '上', '学期必须来自目录');
    assert.match(String(insert.params[6]), /^公共教材\/初一上\/数学\//, 'source_path 要指到公共目录');
  });
});

test('导入：mediaId 不在该生年级范围内 → 400，且不写任何一行', async () => {
  await withSharedEnv(async () => {
    const client = makeClient({ grade: '初一' });
    await assert.rejects(
      importTextbook(client, makeCtx(), {
        studentId: 'stu_1',
        subject: '数学',
        mediaId: 'm9', // 高三的书
        source: 'shared',
      }),
      (e) => e.status === 400 && /不在公共教材库/.test(e.message),
    );
    assert.equal(
      client.queries.some((q) => /insert into subject_book/.test(q.sql)),
      false,
      '被拒的导入不该留下任何行',
    );
  });
});

test('导入：拿「初一下」的书给档案「初一上」的孩子 → 400，且不写任何一行', async () => {
  await withSharedEnv(async () => {
    const client = makeClient({ grade: '初一', term: '上' });
    await assert.rejects(
      importTextbook(client, makeCtx(), {
        studentId: 'stu_1',
        subject: '数学',
        mediaId: 'm4', // 初一下的数学
        source: 'shared',
      }),
      (e) => e.status === 400 && /不在公共教材库/.test(e.message),
    );
    assert.equal(
      client.queries.some((q) => /insert into subject_book/.test(q.sql)),
      false,
      '列表里看不到的书，直接调接口也不该能导进来',
    );
  });
});

test('导入：学生没填年级 → 400 并指出下一步（不要静默挑一本书）', async () => {
  await withSharedEnv(async () => {
    await assert.rejects(
      importTextbook(makeClient({ grade: '' }), makeCtx(), {
        studentId: 'stu_1',
        subject: '数学',
        mediaId: 'm1',
        source: 'shared',
      }),
      (e) => e.status === 400 && /填好年级/.test(e.message),
    );
  });
});

test('导入：缺公共库配置 → 400 说清楚，而不是 500', async () => {
  await withoutSharedEnv(async () => {
    await assert.rejects(
      importTextbook(makeClient(), makeCtx(), {
        studentId: 'stu_1',
        subject: '数学',
        mediaId: 'm1',
        source: 'shared',
      }),
      (e) => e.status === 400 && /还没配置公共教材库/.test(e.message),
    );
  });
});
