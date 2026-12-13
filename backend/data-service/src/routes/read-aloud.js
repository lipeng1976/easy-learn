import { badRequest, notFound } from '../../../shared/errors.js';
import { requireVisibleStudent } from '../auth.js';
import { rowsToApi } from '../mapper.js';
import { toInt, toText, toTs, requireText } from '../coerce.js';
import { binaryResponse } from '../http.js';
import { isServerImageKey } from '../imagestore.js';
import { kindOfMime } from '../attachments.js';
import { requireImageStore } from './homework.js';

/**
 * 朗读打卡记录。
 *
 * ## 写接口只认服务端复算后的值
 *
 * 时长来自客户端录音插件（这是唯一的真值来源），但**积分必须服务端说了算**：
 * 客户端说「这次 20 分」就直接存 20 分，等于把积分系统关掉。
 * 所以这里按 `duration_sec` 走与客户端同一份阶梯常量复算，
 * 不一致时以服务端值为准并在响应里回传，客户端据此纠正本地显示。
 *
 * ## 同一天同一篇可以记多条
 *
 * 第一版按 (student_id, dedupe_key) 唯一约束去重，结果是孩子重读同一篇时
 * 第二条被数据库直接挡掉 —— 界面上表现为「重新朗读永远只有第一条记录」。
 * 现在每条录音都留一行；幂等改由**主键 id** 承担（重试 / 双击撞同一个 id）。
 *
 * 分数另有闸门：**每天朗读积分封顶 [READ_ALOUD_DAILY_CAP]**。
 * 达到上限后记录照常保存、只是这一条 0 分 —— 不让孩子白读，也不给刷分空间。
 */

const SUBJECTS = new Set(['英语', '语文']);
const MATERIAL_TYPES = new Set(['app', 'self']);

// 与前端 point_model.dart 的 kReadAloudTiers 必须逐字一致。
// 两份常量是刻意分开的（跨语言没有共享常量的干净办法），
// 所以必须有一条跨栈对照判据盯住它们，改一处忘了另一处会立刻红。
const TIERS = [
  { seconds: 60, multiplier: 1 },
  { seconds: 300, multiplier: 2 },
  { seconds: 600, multiplier: 4 },
];

/**
 * 每天朗读打卡的积分上限。
 *
 * 与前端 `kReadAloudDailyCap` 必须一致，判据 `read-aloud.test.js` 跨栈比对。
 *
 * 为什么需要它：允许同一篇反复记多条之后，没有上限就等于「反复点 10 分钟
 * 领 4 倍分」。封顶按**自然日**算（Asia/Shanghai，不是 UTC —— 晚上 8 点后
 * 用 UTC 会跨到第二天，孩子的分数凭空少一半）。
 */
export const READ_ALOUD_DAILY_CAP = 30;

/** 达到的最高一档倍数；没到 1 分钟（有效朗读门槛）返 0。 */
export function readAloudMultiplier(durationSec) {
  let m = 0;
  for (const t of TIERS) {
    if (durationSec >= t.seconds) m = t.multiplier;
  }
  return m;
}

export async function listReadAloudLogs(client, ctx, query = {}) {
  // 家长端会带「当前选中的孩子」：不显式过滤的话，两个孩子的记录会混在同一张
  // 列表里 —— 方块上写「今天已朗读 2 次」，其实一次是大宝、一次是二宝。
  // 传了就必须在可见范围内，越界走 `requireVisibleStudent` 的 403。
  const requested = String(toText(query?.studentId) ?? '').trim();
  const students =
    requested === ''
      ? ctx.students
      : [requireVisibleStudent(ctx.visibleStudents, requested)];

  const r = await client.query(
    `select * from read_aloud_log
      where student_id = any($1::text[])
      order by submitted_at desc, id`,
    [students],
  );
  return { items: rowsToApi(r.rows) };
}

export async function saveReadAloudLog(client, ctx, body) {
  const studentId = requireVisibleStudent(ctx.visibleStudents, body?.studentId);
  const dedupeKey = String(requireText(body?.dedupeKey, 'dedupeKey') ?? '').trim();
  if (!dedupeKey) throw badRequest('缺少 dedupeKey');

  const subject = String(toText(body?.subject) ?? '英语').trim();
  if (!SUBJECTS.has(subject)) throw badRequest('subject 只能是 英语/语文');
  const materialType = String(toText(body?.materialType) ?? 'self').trim();
  if (!MATERIAL_TYPES.has(materialType)) throw badRequest('materialType 只能是 app/self');

  const durationSec = toInt(body?.durationSec) ?? 0;
  if (durationSec < 0 || durationSec > 4 * 3600) {
    throw badRequest('durationSec 超出合理范围');
  }

  // 服务端复算积分：基础分从请求里来（家长设置值），乘以时长档倍数。
  // 基础分上限 100，防止一个超大数被当成正常配置写进账本。
  const basePoints = toInt(body?.basePoints) ?? 0;
  if (basePoints < 0 || basePoints > 100) throw badRequest('basePoints 超出合理范围');
  const multiplier = readAloudMultiplier(durationSec);
  const raw = multiplier === 0 ? 0 : basePoints * multiplier;

  // 当日已发多少分。日期必须按 Asia/Shanghai 切 —— 用 UTC 的话，
  // 晚上 8 点之后写的每一条都算到「明天」，当天的上限就永远碰不到。
  const used = await client.query(
    `select coalesce(sum(points), 0)::int as used
       from read_aloud_log
      where student_id = $1
        and (submitted_at at time zone 'Asia/Shanghai')::date
          = (now() at time zone 'Asia/Shanghai')::date`,
    [studentId],
  );
  const usedToday = Number(used.rows[0]?.used ?? 0) || 0;
  const remaining = Math.max(0, READ_ALOUD_DAILY_CAP - usedToday);
  const points = Math.min(raw, remaining);

  // 音频键**只接受本服务端存储键**，且必须落在该学生自己的目录下。
  // 客户端能决定的只是「用我刚传上去的那个键」；不校验的话，一个人可以把
  // 别人的 storageKey 写进自己这行，于是家长端一播就放出别人家孩子的录音。
  // 空串是合法值（上传失败 / 无云部署），那只是「这条记录没有音频」。
  const audioKey = String(toText(body?.audioKey) ?? '').trim();
  const audioMime = String(toText(body?.audioMime) ?? '').trim();
  if (audioKey !== '') {
    if (!isServerImageKey(audioKey)) throw badRequest('audioKey 不是本服务的存储键');
    const segments = audioKey.split('/');
    if (segments.length !== 3 || segments[1] !== studentId) {
      throw badRequest('audioKey 不属于该学生');
    }
    if (kindOfMime(audioMime) !== 'audio') throw badRequest('audioMime 必须是音频类型');
  }

  const r = await client.query(
    `insert into read_aloud_log
       (id, student_id, subject, material_type, material_id, material_title,
        duration_sec, audio_path, audio_mime, base_points, points,
        started_at, submitted_at, dedupe_key)
     values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,now(),$13)
     on conflict (id) do nothing
     returning *`,
    [
      String(requireText(body?.id, 'id') ?? '').trim(),
      studentId,
      subject,
      materialType,
      String(toText(body?.materialId) ?? ''),
      String(toText(body?.materialTitle) ?? '自备素材'),
      durationSec,
      audioKey,
      audioKey === '' ? '' : audioMime,
      basePoints,
      points,
      toTs(body?.startedAt),
      dedupeKey,
    ],
  );

  // 主键撞了 = 同一次录音被重复提交（重试、双击、弱网重发）。
  // **不是错误**：把已存在的那行原样回给客户端，积分也用那一行的，
  // 否则界面会按本地算的分显示「+20」而账本里只有 5。
  if (!r.rows[0]) {
    const again = await client.query(
      'select * from read_aloud_log where id = $1 and student_id = $2',
      [String(requireText(body?.id, 'id') ?? '').trim(), studentId],
    );
    const row = again.rows[0];
    if (!row) throw badRequest('id 已被占用');
    return {
      saved: true,
      duplicated: true,
      points: row.points ?? 0,
      dailyCap: READ_ALOUD_DAILY_CAP,
      item: rowsToApi([row])[0],
    };
  }

  return {
    saved: true,
    duplicated: false,
    points,
    dailyCap: READ_ALOUD_DAILY_CAP,
    item: rowsToApi(r.rows)[0],
  };
}

/**
 * 删除一条朗读记录。
 *
 * ## 只删这一行，音频字节留着
 *
 * 存储层（`imagestore` / `ossimagestore`）刻意没有删除接口 —— 加一个会
 * 让「附件只能读、不能改」这条已经稳定的约定破口。孤儿字节的代价是磁盘，
 * 而误删别人录音的代价是数据丢失。配额按学生算，长期看仍然可控。
 *
 * ## 越界当不存在
 *
 * 条件直接下推 `student_id = any(ctx.students)`：家长能删自己孩子的，
 * 学生只能删自己的，别人的 id 一律 404 —— 不泄露「这条记录存在」。
 */
export async function deleteReadAloudLog(client, ctx, body) {
  const id = String(requireText(body?.id, 'id') ?? '').trim();
  const r = await client.query(
    `delete from read_aloud_log
      where id = $1 and student_id = any($2::text[])
      returning *`,
    [id, ctx.students],
  );
  if (!r.rows[0]) throw notFound('朗读记录不存在，或不在你的可见范围内');
  return { deleted: true, item: rowsToApi(r.rows)[0] };
}

/**
 * 上传一段朗读录音的字节。
 *
 * ## 为什么复用作业附件的存储
 *
 * 「字节存哪儿、键怎么长、按类型限多大」这三件事在 `attachments.js` +
 * `imagestore.js` / `ossimagestore.js` 里已经定过一次。朗读录音是同一类东西，
 * 再写一套存储只会让 `IMAGE_DRIVER` 的语义分叉 —— 本机走 fs、云上走 oss
 * 这种切换，多一处实现就多一处漏配，而漏配的症状是「照片好好的、录音传不上」。
 *
 * ## 为什么收原始字节而不是 base64
 *
 * 与照片同一条理由（见 `uploadHomeworkImage`）：base64 让链路上凭空胖三分之一，
 * 两端各多一次编解码，而编解码正是把二进制弄坏的最常见入口。
 *
 * ## 归属校验是白送的
 *
 * `requireVisibleStudent` 之下，学生只能往自己名下传；家长是他已结伴的孩子。
 * 于是「往别人名下塞录音」在结构上不成立，不必另写一条判断。
 */
export async function uploadReadAloudAudio(client, ctx) {
  const store = requireImageStore(ctx);
  const query = ctx.query ?? {};
  const studentId = requireVisibleStudent(ctx.visibleStudents, query.studentId);
  const mimeType = requireText(query.mimeType, 'mimeType');

  // 先判类型再落盘：`store.put` 已经把非法 MIME 挡在外面，但那时字节还没写；
  // 这里额外要求必须是**音频**，否则「上传一段视频当朗读录音」会安静地存进去，
  // 等到家长点播放才表现为「播放器打不开」。
  if (kindOfMime(mimeType) !== 'audio') {
    throw badRequest(`朗读录音只接受音频，收到：${mimeType}`);
  }

  const saved = await store.put({ studentId, bytes: ctx.rawBody, mimeType });
  return { studentId, ...saved };
}

/**
 * 按**记录 id** 取朗读录音的字节。
 *
 * ## 鉴权就是 RLS，不另写一套
 *
 * 收 `id` 而不是 `storageKey`（与 `readHomeworkImageBytes` 同一条规矩）：
 * 客户端能决定的只有「哪一行」，「那一行的字节在哪」由数据库说了算 ——
 * 路径穿越因此不是「记得校验」的问题，而是「没有入口」的问题。
 *
 * 家长能不能听到，取决于这条 `read_aloud_log` 行在不在他的可见集合里
 * （`ctx.students` = 已结伴的孩子）。解除结伴之后，同一个 id 立刻变成 404，
 * 不需要额外的权限表 —— 也不会出现「权限判断与列表可见性漂开」那种老问题。
 */
export async function readReadAloudAudio(client, ctx, query) {
  const store = requireImageStore(ctx);
  const id = requireText(query?.id, 'id');

  const r = await client.query(
    `select audio_path, audio_mime from read_aloud_log
      where id = $1 and student_id = any($2::text[])`,
    [id, ctx.students],
  );
  const row = r.rows[0];
  if (!row) throw notFound('朗读记录不存在，或不在你的可见范围内');
  if (!row.audio_path) {
    // 与「行不存在」刻意分开：这条记录是真的，只是当初没传上去
    // （或录在没配存储的部署上）。家长看到「没有录音」，而不是「记录没了」。
    throw notFound('这条朗读记录没有上传录音');
  }

  const bytes = await store.get(row.audio_path);
  return binaryResponse(row.audio_mime || 'audio/mp4', bytes);
}

