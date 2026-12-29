import assert from 'node:assert/strict';
import test from 'node:test';

/**
 * 萌宠判据（纯假 client，不碰真库）。
 *
 * 盯两类「静默不对」：
 *   ① 状态云同步（046）：越界 studentId 不能读写（403），不能靠 RLS 静默变空；
 *      状态整行 upsert 字段落库顺序/类型正确（adopted 0/1、petId 默认 cat）；
 *      流水重复 id 幂等忽略（on conflict do nothing），且空 id 明确 400。
 *   ② 技能视频（047）：视频不再打进 APK，客户端解锁后首次播放才来取 ——
 *      所以「清单口径」「三种失败 reason」「上传落库顺序」漂了都**不报错**，
 *      只表现为「点播放永远黑屏」或「上传成功了却播不出来」。
 */

function makeClient({ stateRow = null, ledgerRows = [], videoRow = null, catalogRow = null, assetRow = null } = {}) {
  const log = [];
  return {
    log,
    async query(sql, params = []) {
      log.push({ sql, params });
      if (/select \* from pet_state where student_id = \$1/.test(sql)) {
        return stateRow ? { rowCount: 1, rows: [stateRow] } : { rowCount: 0, rows: [] };
      }
      if (/select \* from pet_ledger where student_id = \$1/.test(sql)) {
        return { rowCount: ledgerRows.length, rows: ledgerRows };
      }
      if (/select storage_key, mime_type from pet_skill_video where skill_id = \$1/.test(sql)) {
        return videoRow ? { rowCount: 1, rows: [videoRow] } : { rowCount: 0, rows: [] };
      }
      if (/select version, pets_json, skills_json, outfits_json, (rules_json, )?updated_at\s+from pet_catalog/.test(sql)) {
        return catalogRow ? { rowCount: 1, rows: [catalogRow] } : { rowCount: 0, rows: [] };
      }
      if (/select storage_key, mime_type from pet_asset where asset_key = \$1/.test(sql)) {
        return assetRow ? { rowCount: 1, rows: [assetRow] } : { rowCount: 0, rows: [] };
      }
      if (/insert into pet_state/.test(sql)) {
        return { rowCount: 1, rows: [{ student_id: params[0], pet_id: params[1] }] };
      }
      if (/insert into pet_ledger/.test(sql)) {
        return { rowCount: 1, rows: [] };
      }
      if (/insert into pet_skill_video/.test(sql)) {
        return { rowCount: 1, rows: [] };
      }
      return { rowCount: 0, rows: [] };
    },
  };
}

function parentCtx() {
  return { userId: 'parent-1', role: 'parent', visibleStudents: ['s1', 's2'] };
}

/**
 * 假 imageStore。
 *
 * `signDirectGet` 刻意可关 —— fs 后端**没有**这个方法（`attachments.test.js`
 * 钉住过），而「有没有这个方法」正是路由决定回 503 还是回直读位置的分界。
 */
function makeStore({ ready = true, signDirectGet = null, putResult = null, getBytes = null } = {}) {
  const calls = { put: [], get: [], sign: [] };
  return {
    calls,
    ready,
    async put({ studentId, bytes, mimeType }) {
      calls.put.push({ studentId, bytes, mimeType });
      if (putResult) return putResult;
      return { storageKey: '20261226/pet_skills/fake.mp4', byteSize: bytes.length, mimeType };
    },
    async get(storageKey) {
      calls.get.push(storageKey);
      return getBytes ?? Buffer.from('video-bytes');
    },
    ...(signDirectGet
      ? { signDirectGet(key) { calls.sign.push(key); return signDirectGet(key); } }
      : {}),
  };
}

/**
 * 造一个 ctx（`app.js` 的 `scoped` 形状：`query` 与 `rawBody` 都挂在 ctx 上）。
 *
 * ⚠️ 但**读 query 的 handler 拿到的不是它** —— 见下面的 `videoQuery`。
 */
function storeCtx(store, { query = {}, rawBody = null } = {}) {
  return {
    userId: 'parent-1',
    role: 'parent',
    visibleStudents: ['s1', 's2'],
    imageStore: store,
    query,
    rawBody,
  };
}

/**
 * 按 `app.js` 的真实调用形状执行一个 handler：`route.handler(client, scoped, input)`。
 *
 * ⚠️ **第三参不是可选的**。`app.js:642` 是 `route.handler(client, scoped, input)`，
 * 而 `signPetSkillVideo` / `readPetSkillVideoBytes` 的签名是 `(client, ctx, query)` ——
 * 它们读的是**第三参**，不是 `ctx.query`（`ctx.query` 只给 raw 路由用）。
 * 只传两参时 query 是 undefined，`requireVisibleStudent` 抛「缺少 studentId」，
 * 症状看着像鉴权坏了，其实是测试少传了一个参数 —— 本轮真栽过，
 * 而且六条用例一起红，第一条的报错还指向 auth.js，很容易往错的方向查。
 *
 * `uploadPetSkillVideo` 反过来只收 `(client, ctx)`、读 `ctx.query` 与 `ctx.rawBody`，
 * 所以对它是无害的多余实参 —— 两种形状用同一个入口，正是这里要钉住的东西。
 */
async function callRoute(handler, client, ctx) {
  return handler(client, ctx, ctx.query);
}

test('GET /data/pet/sync 按 studentId 查两张表，字段转 camelCase', async () => {
  const { getPetSync } = await import('../src/routes/pet.js');
  const client = makeClient({
    stateRow: {
      student_id: 's1', pet_id: 'cat', adopted: 1, pet_name: '猫玲薇',
      intimacy: 12, adopted_at: '2026-12-25T10:00:00.000',
      outfit_id: 'S0', owned_outfits: 'S0', unlocked_skill_ids: '1',
      skill_names_json: '{}', previous_names_json: '{}',
      last_feed_item: '小鱼干', consecutive_same_food: 1,
      last_feed_day: '2026-12-26', last_bonus_day: '2026-12-26',
      daily_pet_count: 2, daily_quota_date: '2026-12-26', daily_quota_used: 0,
    },
    ledgerRows: [{
      id: 'pf_1', student_id: 's1', type: 'feed', wallet: 'fish', amount: -5,
      from_wallet: null, to_wallet: null, rate: null, daily_quota_used: 0,
      created_at: '2026-12-26T08:00:00.000',
    }],
  });
  const out = await getPetSync(client, parentCtx(), { studentId: 's1' });
  assert.equal(out.studentId, 's1');
  assert.equal(out.states.length, 1);
  assert.equal(out.states[0].petId, 'cat');
  assert.equal(out.states[0].adopted, 1);
  assert.equal(out.states[0].petName, '猫玲薇');
  assert.equal(out.ledger.length, 1);
  assert.equal(out.ledger[0].id, 'pf_1');
  assert.equal(out.ledger[0].amount, -5);
  // 查询参数必须是本次可见的 studentId
  const syncQueries = client.log.filter((one) => /select \* from pet_/.test(one.sql));
  assert.equal(syncQueries.length, 2);
  assert.ok(syncQueries.every((one) => one.params[0] === 's1'));
});

test('越界 studentId：读/写都 403，不靠 RLS 静默', async () => {
  const { getPetSync, savePetState, appendPetLedger } = await import('../src/routes/pet.js');
  await assert.rejects(
    () => getPetSync(makeClient(), parentCtx(), { studentId: '别人的孩子' }),
    (e) => e.code === 'forbidden',
  );
  await assert.rejects(
    () => savePetState(makeClient(), parentCtx(), { studentId: '别人的孩子', petId: 'cat' }),
    (e) => e.code === 'forbidden',
  );
  await assert.rejects(
    () => appendPetLedger(makeClient(), parentCtx(), { studentId: '别人的孩子', id: 'pf_1' }),
    (e) => e.code === 'forbidden',
  );
});

test('savePetState：整行 upsert，adopted 落 0/1，缺 petId 兜 cat', async () => {
  const { savePetState } = await import('../src/routes/pet.js');
  const client = makeClient();
  await savePetState(client, parentCtx(), {
    studentId: 's1',
    adopted: true,
    petName: '猫玲薇',
    intimacy: '7',
    skillNamesJson: '{"1":"喵"}',
  });
  const write = client.log.find((one) => /insert into pet_state/.test(one.sql));
  assert.ok(write, '必须执行 insert into pet_state');
  assert.match(write.sql, /on conflict \(student_id, pet_id\) do update/);
  assert.equal(write.params[0], 's1');
  assert.equal(write.params[1], 'cat', '缺 petId 时兜 cat');
  assert.equal(write.params[2], 1, 'adopted=true 必须落 1（客户端 fromMap 只认 ==1）');
  assert.equal(write.params[3], '猫玲薇');
  assert.equal(write.params[4], 7, 'intimacy 字符串也要转整数');
  assert.equal(write.params[9], '{"1":"喵"}');
  // 未传的列给默认值而不是 undefined
  assert.equal(write.params[5], '');
  assert.equal(write.params[6], 'S0');
  assert.equal(write.params[16], '');
  assert.equal(write.params[17], 0);
});

test('savePetState：adopted=0 落 0；petId 显式传入原样落库', async () => {
  const { savePetState } = await import('../src/routes/pet.js');
  const client = makeClient();
  await savePetState(client, parentCtx(), { studentId: 's1', petId: 'ice', adopted: 0 });
  const write = client.log.find((one) => /insert into pet_state/.test(one.sql));
  assert.equal(write.params[1], 'ice');
  assert.equal(write.params[2], 0);
});

test('appendPetLedger：on conflict do nothing 幂等；空 id 400', async () => {
  const { appendPetLedger } = await import('../src/routes/pet.js');
  const client = makeClient();
  await appendPetLedger(client, parentCtx(), {
    studentId: 's1', id: 'pf_9', type: 'feed', wallet: 'fish', amount: -5,
    fromWallet: null, toWallet: null, rate: null, dailyQuotaUsed: 3,
    createdAt: '2026-12-26T08:00:00.000',
  });
  const write = client.log.find((one) => /insert into pet_ledger/.test(one.sql));
  assert.ok(write);
  assert.match(write.sql, /on conflict \(id\) do nothing/);
  assert.equal(write.params[0], 'pf_9');
  assert.equal(write.params[1], 's1');
  assert.equal(write.params[2], 'feed');
  assert.equal(write.params[4], -5);
  assert.equal(write.params[5], null);
  assert.equal(write.params[7], null);
  assert.equal(write.params[8], 3);

  await assert.rejects(
    () => appendPetLedger(makeClient(), parentCtx(), { studentId: 's1', id: '   ' }),
    (e) => e.code === 'bad_request',
  );
});

// ===== 技能视频（047）=====
//
// 这一组盯的是「不报错地不对」。视频从 APK 里搬到服务端之后，
// 任何一条口径漂了都**没有报错**：清单少一条 = 那一招永远显示「视频待导入」；
// 上传落库顺序错 = 上传成功返回 200、播放时 404；reason 混成一个 =
// 客户端把「这条部署不支持直读」当成「视频没了」，从此不再回落。

test('SKILL_VIDEOS 与客户端 kSkillVideos 逐字对齐（11 条，无重复）', async () => {
  const { SKILL_VIDEOS, SKILL_VIDEO_IDS } = await import('../src/routes/pet.js');
  // 客户端 lib/pet/data/pet_skill_video_source.dart 的 kSkillVideos（逐字抄过来）。
  // ⚠️ 这份拷贝是**故意的**：JS 测试读不了 Dart 常量表，只能两边各写一份。
  //    漂了这里会红 —— 这正是它的用处。
  const clientSkillVideos = {
    4: 'skill_ice_barrier.mp4',
    5: 'skill_frost_pierce.mp4',
    7: 'skill_dragon_fang.mp4',
    8: 'skill_ice_sword.mp4',
    9: 'skill_ice_lotus_burst.mp4',
    10: 'skill_ice_fox_shadow.mp4',
    11: 'skill_frost_starfall.mp4',
    12: 'skill_starlight_charge.mp4',
    13: 'skill_heart_wave.mp4',
    14: 'skill_explosive_arrow.mp4',
    15: 'skill_hurricane_power.mp4',
  };
  const serverIds = [...SKILL_VIDEO_IDS].sort((a, b) => a - b);
  assert.deepEqual(
    serverIds,
    Object.keys(clientSkillVideos).map(Number).sort((a, b) => a - b),
    '服务端清单与客户端 kSkillVideos 的技能 id 集合必须相同',
  );
  assert.equal(new Set(serverIds).size, serverIds.length, 'skillId 不能重复');
  for (const one of SKILL_VIDEOS) {
    assert.equal(one.fileName, clientSkillVideos[one.skillId], `技能 ${one.skillId} 文件名`);
    assert.match(one.fileName, /^skill_[a-z_]+\.mp4$/, '文件名必须是素材用的 ASCII 名');
    assert.ok(['cat', 'xiaojiu', 'mengxiaoniu', 'danxiaofen'].includes(one.petId), `技能 ${one.skillId} 的 petId`);
  }
  // 第 1/2/3/6 招是全局招、至今没有视频素材 —— 客户端据此显示「视频待导入」。
  for (const id of [1, 2, 3, 6]) {
    assert.ok(!SKILL_VIDEO_IDS.includes(id), `技能 ${id} 不该有视频`);
  }
});

test('GET /data/pet/skill-videos：静态清单不查库，越界 studentId 403', async () => {
  const { listPetSkillVideos } = await import('../src/routes/pet.js');
  const client = makeClient();
  const out = await listPetSkillVideos(client, parentCtx(), { studentId: 's1' });
  assert.equal(out.videos.length, 11);
  assert.equal(out.videos[0].mimeType, 'video/mp4');
  assert.equal(client.log.length, 0, '清单是代码常量，不该发 SQL');
  await assert.rejects(
    () => listPetSkillVideos(makeClient(), parentCtx(), { studentId: '别人的孩子' }),
    (e) => e.code === 'forbidden',
  );
});

test('上传技能视频：raw 字节进 store.put，落库参数顺序正确', async () => {
  const { uploadPetSkillVideo, SKILL_VIDEO_SEGMENT } = await import('../src/routes/pet.js');
  const store = makeStore();
  const client = makeClient();
  const bytes = Buffer.from('fake mp4 bytes');
  const out = await uploadPetSkillVideo(client, storeCtx(store, {
    query: { studentId: 's1', skillId: '4' },
    rawBody: bytes,
  }));
  // 字节与学生无关 ⇒ 键里的目录段必须是固定词，而不是某个学生的 id
  assert.equal(store.calls.put[0].studentId, SKILL_VIDEO_SEGMENT);
  assert.equal(store.calls.put[0].mimeType, 'video/mp4');
  assert.equal(store.calls.put[0].bytes, bytes);

  const write = client.log.find((one) => /insert into pet_skill_video/.test(one.sql));
  assert.ok(write, '必须执行 insert into pet_skill_video');
  assert.match(write.sql, /on conflict \(skill_id\) do update/, '换素材是覆盖，不是报错');
  assert.equal(write.params[0], 4, '第 1 个参数是 skillId');
  assert.equal(write.params[1], '20261226/pet_skills/fake.mp4', '第 2 个是 storageKey');
  assert.equal(write.params[2], 'video/mp4');
  assert.equal(write.params[3], 'skill_ice_barrier.mp4', '缺 fileName 时兜清单里的文件名');
  assert.equal(write.params[4], bytes.length, '第 5 个是字节数');
  assert.equal(out.skillId, 4);
  assert.equal(out.petId, 'cat');
  assert.equal(out.byteSize, bytes.length);
});

test('上传技能视频：三种非法输入都是 400，不是 500', async () => {
  const { uploadPetSkillVideo } = await import('../src/routes/pet.js');
  const base = { studentId: 's1' };
  const cases = [
    [{ ...base, skillId: 'abc' }, 'skillId 非数字'],
    [{ ...base, skillId: '4.5' }, 'skillId 非整数'],
    [{ ...base, skillId: '1' }, '技能 1 没有登记视频'],
    [{ ...base, skillId: '99' }, '技能 99 没有登记视频'],
  ];
  for (const [query, why] of cases) {
    await assert.rejects(
      () => uploadPetSkillVideo(makeClient(), storeCtx(makeStore(), { query, rawBody: Buffer.from('x') })),
      (e) => e.code === 'bad_request',
      why,
    );
  }
  // 空字节：必须明确 400，不能把 0 字节当成功写进库
  await assert.rejects(
    () => uploadPetSkillVideo(makeClient(), storeCtx(makeStore(), {
      query: { studentId: 's1', skillId: '4' }, rawBody: Buffer.alloc(0),
    })),
    (e) => e.code === 'bad_request',
  );
  // 越界学生：403（这张表没有 student_id 列，可见性全靠这一道闸）
  await assert.rejects(
    () => uploadPetSkillVideo(makeClient(), storeCtx(makeStore(), {
      query: { studentId: '别人的孩子', skillId: '4' }, rawBody: Buffer.from('x'),
    })),
    (e) => e.code === 'forbidden',
  );
});

test('未配置存储：上传/签名/取字节三条都 upload_not_configured 503', async () => {
  const mod = await import('../src/routes/pet.js');
  const notReady = { ready: false };
  const calls = [
    () => mod.uploadPetSkillVideo(makeClient(), storeCtx(notReady, {
      query: { studentId: 's1', skillId: '4' }, rawBody: Buffer.from('x'),
    })),
    () => callRoute(mod.signPetSkillVideo, makeClient(), storeCtx(notReady, { query: { studentId: 's1', skillId: '4' } })),
    () => callRoute(mod.readPetSkillVideoBytes, makeClient(), storeCtx(notReady, { query: { studentId: 's1', skillId: '4' } })),
  ];
  for (const call of calls) {
    await assert.rejects(call, (e) => {
      assert.equal(e.code, 'upload_not_configured');
      assert.equal(e.status, 503);
      return true;
    });
  }
});

test('fs 后端没有 signDirectGet：503 direct_read_unsupported，客户端据此回落', async () => {
  const { signPetSkillVideo } = await import('../src/routes/pet.js');
  const store = makeStore(); // 没有 signDirectGet —— fs 后端就是这样
  await assert.rejects(
    () => callRoute(signPetSkillVideo, makeClient({
      videoRow: { storage_key: '20261226/pet_skills/fake.mp4', mime_type: 'video/mp4' },
    }), storeCtx(store, { query: { studentId: 's1', skillId: '4' } })),
    (e) => {
      assert.equal(e.status, 503);
      assert.equal(e.details.reason, 'direct_read_unsupported');
      assert.equal(e.details.driver, 'fs');
      return true;
    },
  );
});

test('签名直读的另两种失败：not_on_server 404 / storage_not_ready 503', async () => {
  const { signPetSkillVideo } = await import('../src/routes/pet.js');
  const clientWith = (row) => makeClient({ videoRow: row });
  const ctxFor = (store) => storeCtx(store, { query: { studentId: 's1', skillId: '4' } });

  // signDirectGet 返回 null 且键不是服务端键 ⇒ 404（旧设备本地标识，不是「没了」）
  await assert.rejects(
    () => callRoute(signPetSkillVideo, clientWith({ storage_key: 'memory://abc', mime_type: 'video/mp4' }),
      ctxFor(makeStore({ signDirectGet: () => null }))),
    (e) => {
      assert.equal(e.status, 404);
      assert.equal(e.details.reason, 'not_on_server');
      return true;
    },
  );
  // signDirectGet 返回 null 且键是服务端键 ⇒ 503（配置没就绪，别伪装成视频没了）
  await assert.rejects(
    () => callRoute(signPetSkillVideo, clientWith({ storage_key: '20261226/pet_skills/fake.mp4', mime_type: 'video/mp4' }),
      ctxFor(makeStore({ signDirectGet: () => null }))),
    (e) => {
      assert.equal(e.status, 503);
      assert.equal(e.details.reason, 'storage_not_ready');
      return true;
    },
  );
});

test('签名成功：返回签好的头，客户端原样带过去就能流式播', async () => {
  const { signPetSkillVideo } = await import('../src/routes/pet.js');
  const store = makeStore({
    signDirectGet: (key) => ({ readUrl: `https://oss/${key}?sig=x`, headers: { authorization: 'OSS4-HMAC' }, expiresIn: 900 }),
  });
  const client = makeClient({ videoRow: { storage_key: '20261226/pet_skills/fake.mp4', mime_type: 'video/mp4' } });
  const out = await callRoute(signPetSkillVideo, client, storeCtx(store, { query: { studentId: 's1', skillId: '4' } }));
  assert.equal(out.skillId, 4);
  assert.equal(out.mimeType, 'video/mp4');
  assert.equal(out.readUrl, 'https://oss/20261226/pet_skills/fake.mp4?sig=x');
  assert.deepEqual(out.headers, { authorization: 'OSS4-HMAC' });
  assert.equal(out.expiresIn, 900);
  assert.deepEqual(store.calls.sign, ['20261226/pet_skills/fake.mp4']);
});

test('视频还没上传：sign 与 file 都是 404（不是静默空字节）', async () => {
  const mod = await import('../src/routes/pet.js');
  const ctxFor = (store) => storeCtx(store, { query: { studentId: 's1', skillId: '4' } });
  await assert.rejects(
    () => callRoute(mod.signPetSkillVideo, makeClient(), ctxFor(makeStore({ signDirectGet: () => ({ readUrl: 'x', headers: {}, expiresIn: 900 }) }))),
    (e) => e.code === 'not_found',
  );
  await assert.rejects(
    () => callRoute(mod.readPetSkillVideoBytes, makeClient(), ctxFor(makeStore())),
    (e) => e.code === 'not_found',
  );
});

test('GET /data/pet/skill-video/file：raw 字节，不包成功信封', async () => {
  const { readPetSkillVideoBytes } = await import('../src/routes/pet.js');
  const store = makeStore();
  const client = makeClient({ videoRow: { storage_key: '20261226/pet_skills/fake.mp4', mime_type: 'video/mp4' } });
  const out = await callRoute(readPetSkillVideoBytes, client, storeCtx(store, { query: { studentId: 's1', skillId: '4' } }));
  assert.equal(out.status, 200);
  assert.equal(out.headers['content-type'], 'video/mp4');
  assert.equal(out.headers['content-length'], '11');
  assert.equal(Buffer.from(out.body).toString(), 'video-bytes');
  // ⚠️ 关键：raw 路由的返回值**就是响应体本身**，不能是 { ok, data } 信封
  assert.equal(out.ok, undefined, 'raw 响应不包信封');
  assert.deepEqual(store.calls.get, ['20261226/pet_skills/fake.mp4']);
});

test('真 fs store：上传的键必须是服务端键，且字节能逐字节读回', async () => {
  const { uploadPetSkillVideo, readPetSkillVideoBytes } = await import('../src/routes/pet.js');
  const { createImageStore, isServerImageKey } = await import('../src/imagestore.js');
  const { mkdtempSync, rmSync } = await import('node:fs');
  const { tmpdir } = await import('node:os');
  const nodePath = await import('node:path');
  const dir = mkdtempSync(nodePath.join(tmpdir(), 'easylearn-petvid-'));
  try {
    const store = createImageStore({ rootDir: dir });
    const client = makeClient();
    const bytes = Buffer.concat([Buffer.from('mp4ftyp'), Buffer.alloc(2048, 7)]);
    const saved = await uploadPetSkillVideo(client, storeCtx(store, {
      query: { studentId: 's1', skillId: '5', fileName: 'skill_frost_pierce.mp4' },
      rawBody: bytes,
    }));
    // 键必须匹配 SERVER_KEY_PATTERN，否则 store.get 会抛 not_on_server —— 那是「静默播不出来」
    assert.ok(isServerImageKey(saved.storageKey), `键不是服务端键：${saved.storageKey}`);
    assert.match(saved.storageKey, /^20\d{6}\/pet_skills\/[0-9a-f-]+\.mp4$/, `键的形状：${saved.storageKey}`);
    assert.equal(saved.mimeType, 'video/mp4');

    const client2 = makeClient({ videoRow: { storage_key: saved.storageKey, mime_type: 'video/mp4' } });
    const r = await callRoute(readPetSkillVideoBytes, client2, storeCtx(store, { query: { studentId: 's1', skillId: '5' } }));
    assert.equal(Buffer.from(r.body).length, bytes.length);
    assert.ok(Buffer.from(r.body).equals(bytes), '读回的字节必须与上传的逐字节相同');
    assert.match(client2.log.find((one) => /pet_skill_video/.test(one.sql)).sql, /where skill_id = \$1/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('路由已注册：4 条 pet 视频路由在 app.js 里，其中 2 条 raw', async () => {
  const app = await import('../src/app.js');
  const routes = app.buildRoutes ? app.buildRoutes({}) : [];
  const want = [
    ['GET', '/data/pet/skill-videos', false],
    ['PUT', '/data/pet/skill-video', true],
    ['GET', '/data/pet/skill-video/sign', false],
    ['GET', '/data/pet/skill-video/file', true],
    ['GET', '/data/pet/catalog', false],
    ['GET', '/data/pet/asset/file', true],
  ];
  for (const [method, path, raw] of want) {
    const hit = routes.find((one) => one.method === method && one.path === path);
    assert.ok(hit, `缺路由 ${method} ${path}`);
    assert.equal(Boolean(hit.raw), raw, `${method} ${path} 的 raw 标志`);
  }
});

test('POST /data/pet/skill-video/diagnostic：诊断原文写成单行日志，不查库', async () => {
  const { reportPetSkillVideoDiagnostic } = await import('../src/routes/pet.js');
  const lines = [];
  const original = process.stdout.write;
  process.stdout.write = (chunk, ...rest) => {
    lines.push(String(chunk));
    return true;
  };
  try {
    const client = makeClient();
    const ctx = { ...parentCtx(), query: {} };
    const out = await reportPetSkillVideoDiagnostic(client, ctx, {
      studentId: 's1',
      skillId: 4,
      stage: 'cache_save',
      reason: 'FileSystemException: 写不进本机\n伪造一行\r\n空格  压缩',
    });
    assert.deepEqual(out, { ok: true });
    assert.equal(client.log.length, 0, '诊断只写日志，不查库不写库');
    assert.equal(lines.length, 1, '必须是单行，不能让换行伪造日志');
    assert.match(lines[0], /^\[pet-video-diag\] .* skill=4 stage=cache_save student=s1 reason=/);
    assert.ok(lines[0].includes('FileSystemException: 写不进本机 伪造一行 空格 压缩'));
    assert.equal((lines[0].match(/\n/g) ?? []).length, 1, '只在行尾有一个换行，reason 里的换行必须压平');

    await assert.rejects(
      () => reportPetSkillVideoDiagnostic(makeClient(), ctx, {
        studentId: 'other-family', skillId: 4, stage: 'cache_save', reason: 'x',
      }),
      (e) => e.status === 403,
    );
    const app = await import('../src/app.js');
    const routes = app.buildRoutes ? app.buildRoutes({}) : [];
    assert.ok(routes.some((one) => one.method === 'POST' && one.path === '/data/pet/skill-video/diagnostic'));
  } finally {
    process.stdout.write = original;
  }
});

test('GET /data/pet/catalog：目录读库返回 version 与定义；表空静默降级；越界 403', async () => {
  const { readPetCatalog } = await import('../src/routes/pet.js');
  const catalogRow = {
    version: 3,
    pets_json: [{ id: 'cat', name: '猫玲薇' }],
    skills_json: [{ id: 4, name: '冰结界', video: true }],
    outfits_json: [],
    rules_json: { adoptPoints: 100, skillFish: 100 },
  };
  const out = await readPetCatalog(
    makeClient({ catalogRow }),
    parentCtx(),
    { studentId: 's1' },
  );
  assert.equal(out.version, 3);
  assert.equal(out.pets[0].name, '猫玲薇');
  assert.equal(out.skills[0].video, true);
  assert.deepEqual(out.rules, { adoptPoints: 100, skillFish: 100 });

  const empty = await readPetCatalog(makeClient(), parentCtx(), { studentId: 's1' });
  assert.deepEqual(empty, {
    version: 0, pets: [], skills: [], outfits: [],
    rules: { adoptPoints: 100, skillFish: 100 },
  });

  await assert.rejects(
    () => readPetCatalog(makeClient(), parentCtx(), { studentId: 'other-family' }),
    (e) => e.status === 403,
  );
});

test('GET /data/pet/asset/file：按资源键读回字节逐字一致；缺键 404；越界 403', async () => {
  const { readPetAssetBytes } = await import('../src/routes/pet.js');
  const bytes = Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n'), Buffer.alloc(1024, 3)]);
  const store = makeStore({ getBytes: bytes });
  const saved = await store.put({ studentId: 'pet_assets', bytes, mimeType: 'image/png' });
  const client = makeClient({ assetRow: { storage_key: saved.storageKey, mime_type: 'image/png' } });
  const ctx = storeCtx(store, { query: { studentId: 's1', key: '猫玲薇/猫玲薇.png' } });
  const out = await callRoute(readPetAssetBytes, client, ctx);
  assert.ok(Buffer.from(out.body).equals(bytes));
  await assert.rejects(
    () => readPetAssetBytes(client, ctx, { studentId: 's1', key: '' }),
    (e) => e.status === 400,
  );
  await assert.rejects(
    () => readPetAssetBytes(client, ctx, { studentId: 'other-family', key: '猫玲薇/猫玲薇.png' }),
    (e) => e.status === 403,
  );
});
