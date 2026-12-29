import {
  ApiError,
  ErrorCodes,
  badRequest,
  notFound,
} from '../../../shared/errors.js';
import { requireVisibleStudent } from '../auth.js';
import { binaryResponse } from '../http.js';
import { isServerImageKey } from '../imagestore.js';
import { rowToApi, rowsToApi } from '../mapper.js';
import { requireImageStore } from './homework.js';

/**
 * 萌宠状态云同步（046）。
 *
 * ## 为什么有这组路由
 *
 * 原先宠物状态与鱼干流水只存手机本地 SQLite（pet_state / pet_ledger），
 * 可领养花的积分是云端 point_ledger —— 同一账号换台手机，积分少了、猫却
 * 「没领养」；重装/覆盖安装同样看到未领养（2026-12-26 用户报）。
 * 这里把宠物状态与鱼干流水补成账号级数据，客户端本地仍是读写主库
 * （离线可用），登录后由 `SyncedPetRepository` 拉取合并、写入镜像。
 *
 * ## 契约
 *
 * · `GET  /data/pet/sync?studentId=`  → `{ studentId, states, ledger }`
 * · `PUT  /data/pet/state`             → 整行 upsert（主键 (student_id, pet_id)），返回 `{ state }`
 * · `POST /data/pet/ledger`            → 追加一笔流水；id 撞主键（重试）幂等忽略，返回 `{ ok }`
 *
 * 全部走 RLS（app.visible_students）：跨家庭读写被策略挡住，studentId
 * 还必须出现在本次请求的可见集合里（越界 403）。
 *
 * ## 技能视频（047）——**刻意不走 RLS**
 *
 * 视频是**部署级共享内容**：一技能一行，所有家庭读同一份字节，所以
 * `pet_skill_video` 主键就是 `skill_id`、**没有 student_id 列**。可见性只由
 * 路由层收口（`requireVisibleStudent`），越界仍 403。详见
 * `db/migrations/047_pet_skill_video.sql` 文件头。
 *
 * · `GET  /data/pet/skill-videos`           → `{ videos: [{skillId,petId,fileName,mimeType}] }`
 *   （**静态清单**，不查库 —— 哪些招有视频由客户端 `kSkillVideos` 决定，两边逐字对齐）
 * · `PUT  /data/pet/skill-video`（raw 字节）→ 上传一段视频，返回 `{ skillId, ... }`
 * · `GET  /data/pet/skill-video/sign`       → 对象存储签名直读位置（流式播放）
 * · `GET  /data/pet/skill-video/file`（raw）→ 字节回落（fs 后端 / 不支持直读时）
 * · `POST /data/pet/skill-video/diagnostic` → 客户端失败原因上报（只写日志，不落库）
 */

/**
 * 上传技能视频时用的「学生 id」占位。
 *
 * 视频与学生无关，但 `imageStore.put` 的签名要求一个 studentId 用来拼键
 * （`<YYYYMMDD>/<safeSegment(studentId)>/<uuid>.mp4`）。传一个**固定词**而不是
 * 某个学生的 id，是为了让「这段字节属于谁」在键上就能读出来 —— 否则 9 段视频
 * 会散落在 9 个不同学生的目录里，排查时看不出它们是共享内容。
 *
 * ⚠️ 它必须过得了 `safeSegment`（只保留 `[A-Za-z0-9_-]`）：`pet_skills` 是安全的，
 * 而多段路径（如 `pet/skills`）会被压平成 `petskills` —— 那是 imagestore.js 的
 * 既有行为，不是 bug，见 `SERVER_KEY_PATTERN` 只认三段的约束。
 */
export const SKILL_VIDEO_SEGMENT = 'pet_skills';

/** 字段值统一转字符串（undefined/null 落默认空串）。 */
function textOf(value, fallback = '') {
  if (value === undefined || value === null) return fallback;
  return String(value);
}

/** 整数字段容错：非数字落 0。 */
function intOf(value, fallback = 0) {
  const n = Number(value ?? fallback);
  return Number.isFinite(n) ? Math.trunc(n) : fallback;
}

/** adopted 允许客户端传 int 0/1 或 bool，统一落 0/1。 */
function flagOf(value) {
  if (value === true) return 1;
  if (value === false) return 0;
  return intOf(value, 0) === 0 ? 0 : 1;
}

/** 可空整数字段：null/undefined 原样落 NULL，不把「没这个值」写成 0。 */
function nullableIntOf(value) {
  if (value === undefined || value === null || value === '') return null;
  const n = Number(value);
  return Number.isFinite(n) ? Math.trunc(n) : null;
}

/** 可空文本字段：null/undefined 原样落 NULL。 */
function nullableTextOf(value) {
  if (value === undefined || value === null) return null;
  return String(value);
}

/**
 * 拉取某学生的全部宠物状态与鱼干流水。
 *
 * 返回空数组而不是报错：新账号 / 还没领养过就是没有行，
 * 客户端据此把本地留作「未领养」即可（不是异常）。
 */
export async function getPetSync(client, ctx, query) {
  const studentId = requireVisibleStudent(ctx.visibleStudents, query?.studentId);
  const [stateRows, ledgerRows] = await Promise.all([
    client.query(
      `select * from pet_state where student_id = $1 order by pet_id`,
      [studentId],
    ),
    client.query(
      `select * from pet_ledger where student_id = $1 order by created_at, id`,
      [studentId],
    ),
  ]);
  return {
    studentId,
    states: rowsToApi(stateRows.rows),
    ledger: rowsToApi(ledgerRows.rows),
  };
}

/**
 * 写入（整行替换）一只宠物的状态。
 *
 * 冲突走 upsert：同一 (student_id, pet_id) 后写覆盖先写 —— 与客户端
 * 「云端是账号真值」口径一致。返回落库后的整行（rowToApi），
 * 客户端若需要可以回填。
 */
export async function savePetState(client, ctx, body) {
  const studentId = requireVisibleStudent(ctx.visibleStudents, body?.studentId);
  const petId = textOf(body?.petId, 'cat').trim() || 'cat';

  const r = await client.query(
    `insert into pet_state (
       student_id, pet_id, adopted, pet_name, intimacy, adopted_at, outfit_id,
       owned_outfits, unlocked_skill_ids, skill_names_json, previous_names_json,
       last_feed_item, consecutive_same_food, last_feed_day, last_bonus_day,
       daily_pet_count, daily_quota_date, daily_quota_used, updated_at
     ) values (
       $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18, now()
     )
     on conflict (student_id, pet_id) do update set
       adopted = excluded.adopted,
       pet_name = excluded.pet_name,
       intimacy = excluded.intimacy,
       adopted_at = excluded.adopted_at,
       outfit_id = excluded.outfit_id,
       owned_outfits = excluded.owned_outfits,
       unlocked_skill_ids = excluded.unlocked_skill_ids,
       skill_names_json = excluded.skill_names_json,
       previous_names_json = excluded.previous_names_json,
       last_feed_item = excluded.last_feed_item,
       consecutive_same_food = excluded.consecutive_same_food,
       last_feed_day = excluded.last_feed_day,
       last_bonus_day = excluded.last_bonus_day,
       daily_pet_count = excluded.daily_pet_count,
       daily_quota_date = excluded.daily_quota_date,
       daily_quota_used = excluded.daily_quota_used,
       updated_at = now()
     returning *`,
    [
      studentId,
      petId,
      flagOf(body?.adopted),
      textOf(body?.petName, '猫玲薇'),
      intOf(body?.intimacy, 0),
      textOf(body?.adoptedAt, ''),
      textOf(body?.outfitId, 'S0'),
      textOf(body?.ownedOutfits, 'S0'),
      textOf(body?.unlockedSkillIds, '1'),
      textOf(body?.skillNamesJson, '{}'),
      textOf(body?.previousNamesJson, '{}'),
      textOf(body?.lastFeedItem, ''),
      intOf(body?.consecutiveSameFood, 0),
      textOf(body?.lastFeedDay, ''),
      textOf(body?.lastBonusDay, ''),
      intOf(body?.dailyPetCount, 0),
      textOf(body?.dailyQuotaDate, ''),
      intOf(body?.dailyQuotaUsed, 0),
    ],
  );
  return { state: rowToApi(r.rows[0]) };
}

/**
 * 追加一笔鱼干流水。
 *
 * `id` 是客户端生成的确定性主键（领养/兑换/打卡奖励…），
 * `on conflict (id) do nothing` 让重试幂等 —— 不会把同一笔重复记两次，
 * 也不会覆盖已有那一行（幂等忽略）。
 */
export async function appendPetLedger(client, ctx, body) {
  const studentId = requireVisibleStudent(ctx.visibleStudents, body?.studentId);
  const id = textOf(body?.id).trim();
  if (id === '') throw badRequest('缺少流水 id');

  await client.query(
    `insert into pet_ledger (
       id, student_id, type, wallet, amount, from_wallet, to_wallet,
       rate, daily_quota_used, created_at
     ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
     on conflict (id) do nothing`,
    [
      id,
      studentId,
      textOf(body?.type, ''),
      textOf(body?.wallet, ''),
      intOf(body?.amount, 0),
      nullableTextOf(body?.fromWallet),
      nullableTextOf(body?.toWallet),
      nullableIntOf(body?.rate),
      nullableIntOf(body?.dailyQuotaUsed),
      textOf(body?.createdAt, ''),
    ],
  );
  return { ok: true };
}

// ===== 技能视频（047）=====
//
// ## 为什么是「静态清单 + 一张表」，而不是「按学生存 9 行」
//
// 视频是**部署级共享内容**：同一招对所有家庭是同一段字节。所以：
//   · 清单（哪些招有视频）写死在代码里 —— 它由客户端
//     `lib/pet/data/pet_skill_video_source.dart` 的 `kSkillVideos` 决定，
//     两边必须逐字对齐（判据 `test/pet.test.js` 的「清单口径」那条钉住）；
//   · 表里只存「这一招的字节在哪」，一技能一行。
//
// 这样做的代价是这张表**开不了 RLS**（没有 student_id 列可判），
// 可见性改由路由层 `requireVisibleStudent` 收口 —— 越界仍 403。
// 换来的是：换一段素材只上传一次，不必给每个家庭各存一份。

/**
 * 有视频的技能清单。**与客户端 `lib/pet/data/pet_skill_video_source.dart` 的
 * `kSkillVideos` 逐字对齐**。
 *
 * ⚠️ 这里没有第 1/2/3/6 招 —— 那四招是全局招、至今没有视频素材
 * （客户端据此显示「视频待导入」角标）。加一条视频就要**两边同时加**：
 * 只加服务端的话客户端不知道要请求；只加客户端的话请求回来 404。
 */
export const SKILL_VIDEOS = [
  { skillId: 4, petId: 'cat', fileName: 'skill_ice_barrier.mp4' },
  { skillId: 5, petId: 'cat', fileName: 'skill_frost_pierce.mp4' },
  { skillId: 7, petId: 'cat', fileName: 'skill_dragon_fang.mp4' },
  { skillId: 8, petId: 'cat', fileName: 'skill_ice_sword.mp4' },
  { skillId: 9, petId: 'cat', fileName: 'skill_ice_lotus_burst.mp4' },
  { skillId: 10, petId: 'xiaojiu', fileName: 'skill_ice_fox_shadow.mp4' },
  { skillId: 11, petId: 'xiaojiu', fileName: 'skill_frost_starfall.mp4' },
  { skillId: 12, petId: 'mengxiaoniu', fileName: 'skill_starlight_charge.mp4' },
  { skillId: 13, petId: 'mengxiaoniu', fileName: 'skill_heart_wave.mp4' },
  { skillId: 14, petId: 'danxiaofen', fileName: 'skill_explosive_arrow.mp4' },
  { skillId: 15, petId: 'danxiaofen', fileName: 'skill_hurricane_power.mp4' },
];

const SKILL_VIDEO_MIME = 'video/mp4';

/** 按 skillId 找清单行；找不到返回 null。 */
function skillVideoDef(skillId) {
  return SKILL_VIDEOS.find((one) => one.skillId === skillId) ?? null;
}

/**
 * 从 query/body 取 skillId，并确认它在清单里。
 *
 * 为什么要在**入口**就校验：下游三条路（sign / file / upload）都靠它决定
 * 「哪一行」。不在这里收口的话，`skillId=abc` 会被 `Number()` 吞成 NaN，
 * 然后以 NaN 去查库 —— PG 报一个看不懂的类型错，而不是「这一招没有视频」。
 */
function requireSkillId(value) {
  const n = Number(value);
  if (!Number.isFinite(n) || !Number.isInteger(n)) throw badRequest('缺少 skillId');
  const def = skillVideoDef(n);
  if (def === null) throw badRequest(`技能 ${n} 没有登记视频`);
  return { skillId: n, ...def };
}

/**
 * 列出「哪些招有视频」。
 *
 * 返回 `{ videos: [{ skillId, petId, fileName, mimeType }] }`。
 * **不查库** —— 清单是代码里的常量。查库的那一步在 sign / file 里：
 * 那里才需要知道字节现在在哪。
 */
export async function listPetSkillVideos(client, ctx, query) {
  requireVisibleStudent(ctx.visibleStudents, query?.studentId);
  return {
    videos: SKILL_VIDEOS.map((one) => ({ ...one, mimeType: SKILL_VIDEO_MIME })),
  };
}

/**
 * 上传一段技能视频（`raw: true`，请求体就是 mp4 字节）。
 *
 * 元数据走 query（`skillId` / `studentId` / `mimeType` / `fileName`），
 * 与 `uploadHomeworkImage` 同一条理由：body 已经被字节占用了。
 *
 * 写库是 **upsert**：同一招再传一次就是覆盖（换素材的正常动作），
 * 不是报错。旧键**不删** —— 存储层没有删除接口，旧对象留着不影响正确性。
 */
export async function uploadPetSkillVideo(client, ctx) {
  const store = requireImageStore(ctx);
  const query = ctx.query ?? {};
  // studentId 只用来证明「这个人看得见这批视频」；键里用的是固定词
  // （SKILL_VIDEO_SEGMENT），因为字节与学生无关。
  requireVisibleStudent(ctx.visibleStudents, query.studentId);
  const { skillId, fileName } = requireSkillId(query.skillId);
  const mimeType = textOf(query.mimeType, SKILL_VIDEO_MIME).trim() || SKILL_VIDEO_MIME;

  const bytes = ctx.rawBody;
  if (!bytes || bytes.length === 0) throw badRequest('上传内容为空');

  const saved = await store.put({
    studentId: SKILL_VIDEO_SEGMENT,
    bytes,
    mimeType,
  });

  await client.query(
    `insert into pet_skill_video (skill_id, storage_key, mime_type, file_name, byte_size, updated_at)
     values ($1, $2, $3, $4, $5, now())
     on conflict (skill_id) do update set
       storage_key = excluded.storage_key,
       mime_type = excluded.mime_type,
       file_name = excluded.file_name,
       byte_size = excluded.byte_size,
       updated_at = now()`,
    [skillId, saved.storageKey, saved.mimeType, textOf(query.fileName, fileName), saved.byteSize],
  );

  return {
    skillId,
    petId: skillVideoDef(skillId).petId,
    fileName: textOf(query.fileName, fileName),
    storageKey: saved.storageKey,
    mimeType: saved.mimeType,
    byteSize: saved.byteSize,
  };
}

/**
 * 签一个**客户端直读**位置（对象存储）。
 *
 * 客户端拿到 `{ readUrl, headers, expiresIn }` 后直接 GET 那个地址，
 * 函数不经手字节 —— 于是可以流式播放、可以拖进度（Range 不参与签名）。
 *
 * ## 三种失败必须分开（照 `signHomeworkAttachmentRead` 的口径）
 *
 * · fs 后端没有可直读的 HTTP 端点 → 503 `direct_read_unsupported`，
 *   客户端回落到 `/data/pet/skill-video/file`（**不是故障，是这条部署没有这条路**）
 * · 键不是服务端键 → 404 `not_on_server`
 * · 对象存储未就绪 → 503 `storage_not_ready`（配置问题，别伪装成「视频没了」）
 */
export async function signPetSkillVideo(client, ctx, query) {
  const store = requireImageStore(ctx);
  requireVisibleStudent(ctx.visibleStudents, query?.studentId);
  const { skillId } = requireSkillId(query?.skillId);

  const r = await client.query(
    `select storage_key, mime_type from pet_skill_video where skill_id = $1`,
    [skillId],
  );
  const row = r.rows[0];
  if (!row) throw notFound(`技能 ${skillId} 的视频还没上传`);

  if (typeof store.signDirectGet !== 'function') {
    throw new ApiError(
      ErrorCodes.uploadNotConfigured,
      '当前存储后端不支持直读（只有对象存储可以）。'
        + '若要用技能视频直读，请把 IMAGE_DRIVER 配成 oss。',
      {
        status: 503,
        retryable: false,
        details: { driver: 'fs', reason: 'direct_read_unsupported' },
      },
    );
  }

  const signed = store.signDirectGet(row.storage_key);
  if (signed === null) {
    if (!isServerImageKey(row.storage_key)) {
      throw new ApiError(
        ErrorCodes.notFound,
        '该技能视频的字节不在服务端',
        { status: 404, details: { reason: 'not_on_server', storageKey: row.storage_key } },
      );
    }
    throw new ApiError(
      ErrorCodes.uploadNotConfigured,
      '对象存储未就绪，无法签发直读位置',
      { status: 503, retryable: false, details: { reason: 'storage_not_ready' } },
    );
  }

  return { skillId, mimeType: row.mime_type, ...signed };
}

/**
 * 按 skillId 取视频字节（`raw: true`）。
 *
 * 这是签名直读不可用时的**唯一兜底**，也是客户端缓存未命中时会走的路。
 * 函数计算响应体上限 32 MiB，而技能视频 2.6~5.0MB，全部在限内。
 */
export async function readPetSkillVideoBytes(client, ctx, query) {
  const store = requireImageStore(ctx);
  requireVisibleStudent(ctx.visibleStudents, query?.studentId);
  const { skillId } = requireSkillId(query?.skillId);

  const r = await client.query(
    `select storage_key, mime_type from pet_skill_video where skill_id = $1`,
    [skillId],
  );
  const row = r.rows[0];
  if (!row) throw notFound(`技能 ${skillId} 的视频还没上传`);

  const bytes = await store.get(row.storage_key);
  return binaryResponse(row.mime_type, bytes);
}

/**
 * 客户端技能视频失败原因上报（诊断用，**不落库**）。
 *
 * 鸿蒙/卓易通真机没有 adb，客户端 `debugPrint` 拿不到；这条路把
 * loader 里「取字节失败 / 写不进本机 / 字节落盘后仍打不开」的原文
 * 以一行 `[pet-video-diag]` 写进 data-service-local.log，点一次播放
 * 就能从服务端日志定位真因。
 *
 * 安全边界：与其余 `/data/pet/*` 一样走 `requireVisibleStudent`（越界 403）；
 * 不查库、不写库；字段压成单行并截断，避免日志注入与刷屏。
 */
export async function reportPetSkillVideoDiagnostic(client, ctx, body) {
  const studentId = requireVisibleStudent(ctx.visibleStudents, body?.studentId);
  const skillId = intOf(body?.skillId);
  const stage = textOf(body?.stage).replace(/[^A-Za-z0-9_.-]/g, '').slice(0, 40);
  const reason = textOf(body?.reason).replace(/\s+/g, ' ').trim().slice(0, 600);
  process.stdout.write(
    `[pet-video-diag] ${new Date().toISOString()} skill=${skillId} `
    + `stage=${stage || '-'} student=${studentId.slice(0, 64)} reason=${reason}\n`,
  );
  return { ok: true };
}

/** 只给导出用：清单里全部技能 id（判据用它核对与客户端一致）。 */
export const SKILL_VIDEO_IDS = SKILL_VIDEOS.map((one) => one.skillId);

/**
 * 萌宠目录与图片资源（048）——**部署级共享内容**，与 047 同样不开 RLS，
 * 可见性由 `requireVisibleStudent` 收口（越界 403）。
 *
 * · `GET /data/pet/catalog?studentId=` → `{version,pets,skills,outfits}`
 *   迁移未跑 / 表空返回 version=0 空目录，客户端静默回退内置兜底。
 * · `GET /data/pet/asset/file?studentId=&key=`（raw）→ 按资源键取图片字节。
 *   资源键形如 `猫玲薇/猫玲薇.png`（不带 `assets/images/` 前缀）。
 */
export const PET_ASSET_SEGMENT = 'pet_assets';

/** 049 萌宠规则兜底：目录表不可用 / 规则列未迁移时用同一组默认值静默降级。 */
export const DEFAULT_PET_RULES = { adoptPoints: 100, skillFish: 100 };

export async function readPetCatalog(client, ctx, query) {
  requireVisibleStudent(ctx.visibleStudents, query?.studentId);
  const empty = {
    version: 0, pets: [], skills: [], outfits: [], rules: DEFAULT_PET_RULES,
  };
  try {
    const r = await client.query(
      `select version, pets_json, skills_json, outfits_json, rules_json, updated_at
       from pet_catalog where id = 1`,
    );
    const row = r.rows[0];
    if (!row) return empty;
    return {
      version: Number(row.version),
      pets: row.pets_json,
      skills: row.skills_json,
      outfits: row.outfits_json,
      rules: row.rules_json ?? DEFAULT_PET_RULES,
      updatedAt: row.updated_at,
    };
  } catch (e) {
    if (e?.code === '42P01') return empty;
    // 049 未迁移时列不存在：仍把目录下发，规则走兜底，不拖垮前台。
    if (e?.code === '42703') {
      const r = await client.query(
        `select version, pets_json, skills_json, outfits_json, updated_at
         from pet_catalog where id = 1`,
      );
      const row = r.rows[0];
      if (!row) return empty;
      return {
        version: Number(row.version),
        pets: row.pets_json,
        skills: row.skills_json,
        outfits: row.outfits_json,
        rules: DEFAULT_PET_RULES,
        updatedAt: row.updated_at,
      };
    }
    throw e;
  }
}

export async function readPetAssetBytes(client, ctx, query) {
  const store = requireImageStore(ctx);
  requireVisibleStudent(ctx.visibleStudents, query?.studentId);
  const key = textOf(query?.key).trim();
  if (!key || key.length > 200) throw badRequest('缺资源键 key');
  try {
    const r = await client.query(
      `select storage_key, mime_type from pet_asset where asset_key = $1`,
      [key],
    );
    const row = r.rows[0];
    if (!row) throw notFound('萌宠图片还没上传');
    const bytes = await store.get(row.storage_key);
    return binaryResponse(row.mime_type, bytes);
  } catch (e) {
    if (e?.code === '42P01') throw notFound('萌宠图片还没上传');
    throw e;
  }
}
