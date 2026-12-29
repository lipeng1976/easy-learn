import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
  listChineseLessons,
  listChineseWords,
  listEnglishWords,
} from '../src/routes/dictation.js';
import { IMA_MEDIA_TYPE_FOLDER, IMA_MEDIA_TYPE_MARKDOWN } from '../src/ima_openapi.js';

/**
 * 听写取词判据。
 *
 * · 语文：公共课后词表，只按 book_key + unit_no，不接学生参数。
 * · 英语：公共词表库按**学生档案年级**选文件；文件必须属于当前年级，
 *   且 Unit + From–To 是单元内序号。缺配置 2xx 降级，不弹红条。
 * · 播报清单只有词、没有对错字段（见 dictation_runner_test.dart）。
 */

const ctx = { role: 'parent', userId: 'p1', visibleStudents: ['stu_001'], students: ['stu_001'] };
const WORDS_MD = `# 人教版七年级上册 单词表

## Unit 1 Hello!
unit | ˈjuːnɪt | 单元
starter | ˈstɑːtə(r) | 过渡单元
section | ˈsekʃn | 部分

## Unit 2 Keep Tidy!
bottle | ˈbɒtl | 瓶子
eraser | ɪˈreɪzə(r) | 橡皮
`;

const folder = (mediaId, title) => ({ media_id: mediaId, title, media_type: IMA_MEDIA_TYPE_FOLDER });
const md = (mediaId, title) => ({ media_id: mediaId, title, media_type: IMA_MEDIA_TYPE_MARKDOWN });
const TREE = {
  '': [folder('f_words', '公共词表'), folder('f_textbook', '公共教材')],
  f_words: [folder('f_g7a', '初一上'), folder('f_g8a', '初二上')],
  f_g7a: [md('m_g7a', 'words-英语_七年级上册_人教版.md')],
  f_g8a: [md('m_g8a', 'words-英语_八年级上册_人教版.md')],
  f_textbook: [md('m_textbook', '01_语文.md')],
};

function makeImaFetch(mdText = WORDS_MD) {
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    calls.push(String(url));
    if (String(url).includes('/openapi/wiki/v1/get_knowledge_list')) {
      const body = JSON.parse(init.body ?? '{}');
      return {
        ok: true,
        status: 200,
        text: async () => JSON.stringify({
          code: 0,
          data: { knowledge_list: TREE[body.folder_id ?? ''] ?? [], is_end: true },
        }),
      };
    }
    if (String(url).includes('/openapi/wiki/v1/get_media_info')) {
      return {
        ok: true,
        status: 200,
        text: async () => JSON.stringify({
          code: 0,
          data: { url_info: { url: 'https://cos.example.com/words.md', headers: {} } },
        }),
      };
    }
    return {
      ok: true,
      status: 200,
      headers: { get: () => null },
      arrayBuffer: async () => Buffer.from(mdText, 'utf8'),
    };
  };
  return { fetchImpl, calls };
}

function fakeClient({ grade = '初一', term = '上' } = {}) {
  const sqls = [];
  return {
    sqls,
    async query(sql, params) {
      sqls.push({ sql, params });
      if (/from app_user/.test(sql)) {
        return { rowCount: 1, rows: [{ grade, term }] };
      }
      if (/from dictation_word/.test(sql) && /group by/.test(sql)) {
        return { rows: [{ unit_no: 18, unit_title: '我的白鸽', word_count: 9 }] };
      }
      if (/from dictation_word/.test(sql)) {
        return { rowCount: 3, rows: [
          { word: '喙', pinyin: '', sort_no: 1 },
          { word: '惬意', pinyin: '', sort_no: 2 },
          { word: '邋遢', pinyin: '', sort_no: 3 },
        ] };
      }
      return { rows: [] };
    },
  };
}

async function withSharedEnv(fn) {
  const keys = ['IMA_SHARED_CLIENTID', 'IMA_SHARED_APIKEY', 'IMA_SHARED_KB_ID'];
  const saved = Object.fromEntries(keys.map((k) => [k, process.env[k]]));
  Object.assign(process.env, {
    IMA_SHARED_CLIENTID: 'cid',
    IMA_SHARED_APIKEY: 'key',
    IMA_SHARED_KB_ID: 'kb_shared',
  });
  try {
    // ⚠️ 必须 await，否则 finally 会在请求跑完前就还原 env。
    return await fn();
  } finally {
    for (const k of keys) {
      if (saved[k] === undefined) delete process.env[k];
      else process.env[k] = saved[k];
    }
  }
}

test('语文按 bookKey 列课文，不掺学生维度', async () => {
  const c = fakeClient();
  const res = await listChineseLessons(c, ctx, { bookKey: 'chinese-g7-shang' });
  assert.equal(res.lessons.length, 1);
  assert.equal(res.lessons[0].unitNo, 18);
  assert.ok(!/student_id/.test(c.sqls[0].sql));
});

test('语文取词按 sort_no 顺序，词条带 word', async () => {
  const c = fakeClient();
  const res = await listChineseWords(c, ctx, { bookKey: 'chinese-g7-shang', unitNo: 18 });
  assert.deepEqual(res.words.map((w) => w.word), ['喙', '惬意', '邋遢']);
  assert.ok(res.available);
});

test('英语按学生年级找公共词表，Unit + From/To 取单元内序号', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch();
    const c = fakeClient();
    const res = await listEnglishWords(c, { ...ctx, fetchImpl: ima.fetchImpl }, {
      studentId: 'stu_001', mediaId: 'm_g7a', unitOrder: 1, from: 2, to: 3,
    });
    assert.deepEqual(res.words.map((w) => w.word), ['starter', 'section']);
    assert.equal(res.available, true);
    assert.equal(res.title, '人教版七年级上册 单词表');
    assert.equal(res.unit, 'Unit 1 Hello!');
    assert.equal(res.grade, '初一');
    // 年级只来自学生档案，不是客户端传的。
    assert.deepEqual(c.sqls[0].params, ['stu_001']);
    // 不再走私有 word_entry：跨孩子串词的那条 SQL 根本不该出现。
    assert.ok(!c.sqls.some((s) => /word_entry|word_book/.test(s.sql)));
    // 字典里另一本初二的词表不能被顺手扫进来。
    assert.ok(!res.words.some((w) => w.word === 'bottle'));
    assert.ok(ima.calls.some((url) => url.includes('get_knowledge_list')));
    assert.ok(ima.calls.some((url) => url.includes('get_media_info')));
  });
});

// 公共词表/初一上 的第二份 MD：短语 | 中文，没有音标段。
// 听写按 mediaId 选文件后必须照样出词，否则「选了新词表」= 空词表且无任何报错。
const PHRASE_MD = `# 七年级上册英语短语固定搭配

## Starter Units 1-3
each other | 相互，彼此
speak English | 说英语
can(情态动词) + do | 能做某事

## Unit 1
make friends with sb | 和某人交朋友
`;

test('英语选到 2 段短语词表：照常按 Unit 出词，不因无音标变空', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch(PHRASE_MD);
    const res = await listEnglishWords(fakeClient(), { ...ctx, fetchImpl: ima.fetchImpl }, {
      studentId: 'stu_001', mediaId: 'm_g7a',
    });
    assert.equal(res.available, true);
    assert.equal(res.title, '七年级上册英语短语固定搭配');
    assert.deepEqual(res.words.map((w) => w.word), [
      'each other', 'speak English', 'can(情态动词) + do',
    ]);
    assert.deepEqual(res.units, [
      { unitOrder: 1, unit: 'Starter Units 1-3', wordCount: 3 },
      { unitOrder: 2, unit: 'Unit 1', wordCount: 1 },
    ]);
    assert.ok(res.words.every((w) => w.pinyin === ''), '无音标时 pinyin 为空，不影响播报');
  });
});

test('英语不给 From/To 就是整个 Unit，并回传单元目录', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch();
    const res = await listEnglishWords(fakeClient(), { ...ctx, fetchImpl: ima.fetchImpl }, {
      studentId: 'stu_001', mediaId: 'm_g7a', unitOrder: 1,
    });
    assert.deepEqual(res.words.map((w) => w.word), ['unit', 'starter', 'section']);
    // 缺省即边界：回传的 from/to 是实际范围，前端据此显示「共 N 词」。
    assert.equal(res.from, 1);
    assert.equal(res.to, 3);
    assert.equal(res.unitOrder, 1);
    // 单元目录：前端用它填「Unit 几」下拉，不必猜词表里有哪些单元。
    assert.deepEqual(res.units, [
      { unitOrder: 1, unit: 'Unit 1 Hello!', wordCount: 3 },
      { unitOrder: 2, unit: 'Unit 2 Keep Tidy!', wordCount: 2 },
    ]);
  });
});

/**
 * 🔴 2026-12-11 真机：人教版七上词表是 `Starter Unit 1–3` + `Unit 1–7`
 * 共 10 个 `##`，解析器按出现顺序编号 1..10。界面若拿顺序号拼 `Unit N`，
 * 家长选「6」听到的是 Starter Unit 3 的词，还以为是 App 串词。
 * 口径：`unit` 必须是**标题原文**，顺序号只是寻址键。
 */
const STARTER_MD = `# 人教版七年级上册 单词表

## Starter Unit 1 Hello!
unit | ˈjuːnɪt | 单元

## Starter Unit 2 Keep Tidy!
bottle | ˈbɒtl | 瓶子

## Starter Unit 3 Welcome!
fun | fʌn | 乐趣；快乐

## Unit 1 You and Me
make friends | | 交朋友
`;

test('英语单元名取标题原文，顺序号不被当成 Unit 编号', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch(STARTER_MD);
    const res = await listEnglishWords(fakeClient(), { ...ctx, fetchImpl: ima.fetchImpl }, {
      studentId: 'stu_001', mediaId: 'm_g7a', unitOrder: 3,
    });
    assert.deepEqual(res.units, [
      { unitOrder: 1, unit: 'Starter Unit 1 Hello!', wordCount: 1 },
      { unitOrder: 2, unit: 'Starter Unit 2 Keep Tidy!', wordCount: 1 },
      { unitOrder: 3, unit: 'Starter Unit 3 Welcome!', wordCount: 1 },
      { unitOrder: 4, unit: 'Unit 1 You and Me', wordCount: 1 },
    ]);
    // 选顺序号 3 = Starter Unit 3，绝不是「Unit 3 My School」。
    assert.equal(res.unit, 'Starter Unit 3 Welcome!');
    assert.deepEqual(res.words.map((w) => w.word), ['fun']);
  });
});

test('英语缺 Unit 取词表第一个单元，而不是空词表', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch();
    const res = await listEnglishWords(fakeClient(), { ...ctx, fetchImpl: ima.fetchImpl }, {
      studentId: 'stu_001', mediaId: 'm_g7a',
    });
    assert.equal(res.unitOrder, 1);
    assert.equal(res.unit, 'Unit 1 Hello!');
    assert.deepEqual(res.words.map((w) => w.word), ['unit', 'starter', 'section']);
  });
});

test('英语只给 From / 只给 To 时另一端取边界', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch();
    const c = { ...ctx, fetchImpl: ima.fetchImpl };
    const fromOnly = await listEnglishWords(fakeClient(), c, {
      studentId: 'stu_001', mediaId: 'm_g7a', unitOrder: 1, from: 2,
    });
    assert.deepEqual(fromOnly.words.map((w) => w.word), ['starter', 'section']);
    assert.equal(fromOnly.to, 3);

    const toOnly = await listEnglishWords(fakeClient(), c, {
      studentId: 'stu_001', mediaId: 'm_g7a', unitOrder: 1, to: 2,
    });
    assert.deepEqual(toOnly.words.map((w) => w.word), ['unit', 'starter']);
    assert.equal(toOnly.from, 1);
  });
});

test('英语文件不在当前年级 → 2xx 空词表，不报错', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch();
    const c = fakeClient();
    const res = await listEnglishWords(c, { ...ctx, fetchImpl: ima.fetchImpl }, {
      studentId: 'stu_001', mediaId: 'm_g8a', unitOrder: 1, from: 1, to: 3,
    });
    assert.equal(res.available, false);
    assert.equal(res.reason, 'not_in_grade');
    assert.deepEqual(res.words, []);
    // 越界文件不下载：公共库里别年级的词连字节都不该读。
    assert.ok(!ima.calls.some((url) => url.includes('get_media_info')));
  });
});

test('英语 from>to 400，且参数校验先于查库和读 ima', async () => {
  await withSharedEnv(async () => {
    const ima = makeImaFetch();
    const c = fakeClient();
    await assert.rejects(
      () => listEnglishWords(c, { ...ctx, fetchImpl: ima.fetchImpl }, {
        studentId: 'stu_001', mediaId: 'm_g7a', unitOrder: 1, from: 9, to: 3,
      }),
      (e) => e.code === 'bad_request',
    );
    assert.equal(c.sqls.length, 0);
    assert.equal(ima.calls.length, 0);
  });
});

test('英语缺配置恒 2xx：可用能力没有时静默降级', async () => {
  const keys = ['IMA_SHARED_CLIENTID', 'IMA_SHARED_APIKEY', 'IMA_SHARED_KB_ID'];
  const saved = Object.fromEntries(keys.map((k) => [k, process.env[k]]));
  for (const k of keys) delete process.env[k];
  try {
    const ima = makeImaFetch();
    const c = fakeClient();
    const res = await listEnglishWords(c, { ...ctx, fetchImpl: ima.fetchImpl }, {
      studentId: 'stu_001', mediaId: 'm_g7a', unitOrder: 1, from: 1, to: 3,
    });
    assert.equal(res.configured, false);
    assert.equal(res.reason, 'shared_ima_unavailable');
    assert.deepEqual(res.words, []);
    assert.equal(c.sqls.length, 0);
    assert.equal(ima.calls.length, 0);
  } finally {
    for (const k of keys) {
      if (saved[k] === undefined) delete process.env[k];
      else process.env[k] = saved[k];
    }
  }
});

test('学生角色不传 studentId 也能取公共词表（不空报 400）', async () => {
  await withSharedEnv(async () => {
    const studentCtx = { role: 'student', userId: 'stu_001', visibleStudents: ['stu_001'], students: ['stu_001'] };
    const ima = makeImaFetch();
    const res = await listEnglishWords(fakeClient(), { ...studentCtx, fetchImpl: ima.fetchImpl }, {
      mediaId: 'm_g7a', unitOrder: 1, from: 1, to: 3,
    });
    assert.equal(res.studentId, 'stu_001');
    assert.deepEqual(res.words.map((w) => w.word), ['unit', 'starter', 'section']);
  });
});
