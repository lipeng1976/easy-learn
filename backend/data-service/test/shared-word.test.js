import test from 'node:test';
import assert from 'node:assert/strict';

import { importWordlist, listSharedWordlists } from '../src/routes/word.js';
import { IMA_MEDIA_TYPE_FOLDER, IMA_MEDIA_TYPE_MARKDOWN } from '../src/ima_openapi.js';

/**
 * 公共词表库（`公共词表/<年级><学期>/*.md`）。
 *
 * 与公共教材是同一套配置与降级口径，但**少一层学科目录**：词表目前只有英语，
 * 多一层只会让人建错。这一组只压「词表这条链路也真的按年级取、年级来自目录」，
 * 目录白名单本身由 `shared-ima.test.js` 覆盖。
 */

const WORD_MD = `## Unit 1

apple | ˈæpl | 苹果
banana | bəˈnɑːnə | 香蕉
`;

function folder(mediaId, title) {
  return { media_id: mediaId, title, media_type: IMA_MEDIA_TYPE_FOLDER };
}

function md(mediaId, title) {
  return { media_id: mediaId, title, media_type: IMA_MEDIA_TYPE_MARKDOWN };
}

const TREE = {
  '': [folder('f_root', '公共词表'), folder('f_teach', '教学资料')],
  f_root: [folder('f_g7a', '初一上'), folder('f_g7b', '初一下'), folder('f_g8a', '初二上')],
  f_g7a: [md('w1', '人教版七上词表.md')],
  f_g7b: [md('w2', '人教版七下词表.md')],
  // 原始全文（NN_ 前缀）放在初二上，不干扰初一那组断言。
  f_g8a: [md('w3', '人教版八上词表.md'), md('w_raw', '01_英语_八年级上册_人教版.md')],
};

function makeImaFetch() {
  return async (url, init = {}) => {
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
          data: { url_info: { url: 'https://cos.example.com/word.md', headers: {} } },
        }),
      };
    }
    return {
      ok: true,
      status: 200,
      headers: { get: () => null },
      arrayBuffer: async () => Buffer.from(WORD_MD, 'utf8'),
    };
  };
}

function makeClient({ grade = '初一', term = '上' } = {}) {
  const queries = [];
  return {
    queries,
    query(sql, params = []) {
      queries.push({ sql, params });
      if (/select grade, term from app_user/.test(sql)) {
        return Promise.resolve({ rows: [{ grade, term }], rowCount: 1 });
      }
      if (/from word_book where student_id = \$1 order by/.test(sql)) {
        return Promise.resolve({ rows: [], rowCount: 0 });
      }
      if (/select id from word_book where student_id = \$1 and source_media_id = \$2/.test(sql)) {
        return Promise.resolve({ rows: [], rowCount: 0 });
      }
      if (/select \* from word_book where id = \$1/.test(sql)) {
        // 导入成功后要回读这一行给客户端（R2：写接口返回的那行必须被采纳）。
        return Promise.resolve({
          rows: [{
            id: params[0],
            title: '人教版七上词表',
            unit_count: 1,
            word_count: 2,
            source: 'shared_ima',
            source_path: '公共词表/初一上/人教版七上词表.md',
            grade: '初一',
            term: '上',
          }],
          rowCount: 1,
        });
      }
      return Promise.resolve({ rows: [], rowCount: 1 });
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
    return await fn();
  } finally {
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  }
}

test('词表列表：只回该生年级、该学期的，下册不混进上册', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedWordlists(makeClient(), makeCtx(), { studentId: 'stu_1' });
    assert.equal(r.configured, true);
    assert.equal(r.grade, '初一');
    assert.equal(r.term, '上');
    assert.equal(r.termFiltered, true);
    // w2 在 `初一下/`：档案是「初一上」时不该出现（教材侧同一条规矩）。
    assert.deepEqual(r.books.map((one) => one.mediaId), ['w1']);
    assert.equal(r.books.some((one) => one.mediaId === 'w3'), false, '初二上不该出现在初一');
  });
});

test('词表列表：档案没填学期 → 上下册都列，termFiltered=false', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedWordlists(makeClient({ term: '' }), makeCtx(), { studentId: 'stu_1' });
    assert.equal(r.termFiltered, false);
    assert.deepEqual(r.books.map((one) => one.mediaId).sort(), ['w1', 'w2']);
  });
});

test('词表列表：带 NN_ 前缀的原始全文不出现', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedWordlists(
      makeClient({ grade: '初二', term: '上' }),
      makeCtx(),
      { studentId: 'stu_1' },
    );
    assert.deepEqual(r.books.map((one) => one.mediaId), ['w3'], '骨架在、全文不在');
  });
});

test('词表导入：原始全文的 mediaId → 400，且不写库', async () => {
  await withSharedEnv(async () => {
    const client = makeClient({ grade: '初二', term: '上' });
    await assert.rejects(
      importWordlist(client, makeCtx(), {
        studentId: 'stu_1', mediaId: 'w_raw', source: 'shared',
      }),
      (e) => e.status === 400 && /不在公共词表库/.test(e.message),
    );
    assert.equal(client.queries.some((q) => /insert into word_book/.test(q.sql)), false);
  });
});

test('词表列表：没填年级 → grade_missing，不是「没有词表」', async () => {
  await withSharedEnv(async () => {
    const r = await listSharedWordlists(
      makeClient({ grade: '' }),
      makeCtx(),
      { studentId: 'stu_1' },
    );
    assert.equal(r.reason, 'grade_missing');
    assert.deepEqual(r.books, []);
  });
});

test('词表列表：缺配置 → configured:false，已导入的书照常回', async () => {
  const saved = { ...process.env };
  delete process.env.IMA_SHARED_CLIENTID;
  delete process.env.IMA_SHARED_APIKEY;
  delete process.env.IMA_SHARED_KB_ID;
  try {
    const r = await listSharedWordlists(makeClient(), makeCtx(), { studentId: 'stu_1' });
    assert.equal(r.configured, false);
    assert.equal(r.reason, 'shared_ima_unavailable');
    assert.deepEqual(r.imported, []);
  } finally {
    process.env = saved;
  }
});

test('词表导入：年级学期取目录，请求体传初二也覆盖不掉', async () => {
  await withSharedEnv(async () => {
    const client = makeClient({ grade: '初一' });
    await importWordlist(client, makeCtx(), {
      studentId: 'stu_1',
      mediaId: 'w1',
      source: 'shared',
      grade: '初二',
      term: '下',
    });
    const insert = client.queries.find((q) => /insert into word_book/.test(q.sql));
    assert.ok(insert, '应该写入了 word_book');
    // 参数顺序：id, studentId, ownerUserId, title, source, mediaId, sourcePath, unitCount, wordCount, grade, term
    assert.equal(insert.params[4], 'shared_ima');
    assert.equal(insert.params[9], '初一');
    assert.equal(insert.params[10], '上');
    assert.match(String(insert.params[6]), /^公共词表\/初一上\//);
  });
});

test('词表导入：拿「初一下」的词表给档案「初一上」的孩子 → 400，且不写库', async () => {
  await withSharedEnv(async () => {
    const client = makeClient({ grade: '初一', term: '上' });
    await assert.rejects(
      importWordlist(client, makeCtx(), {
        studentId: 'stu_1',
        mediaId: 'w2', // 初一下的词表
        source: 'shared',
      }),
      (e) => e.status === 400 && /不在公共词表库/.test(e.message),
    );
    assert.equal(
      client.queries.some((q) => /insert into word_book/.test(q.sql)),
      false,
    );
  });
});

test('词表导入：mediaId 不在该生年级内 → 400，且不写库', async () => {
  await withSharedEnv(async () => {
    const client = makeClient({ grade: '初一' });
    await assert.rejects(
      importWordlist(client, makeCtx(), {
        studentId: 'stu_1',
        mediaId: 'w3', // 初二上
        source: 'shared',
      }),
      (e) => e.status === 400 && /不在公共词表库/.test(e.message),
    );
    assert.equal(
      client.queries.some((q) => /insert into word_book/.test(q.sql)),
      false,
    );
  });
});
