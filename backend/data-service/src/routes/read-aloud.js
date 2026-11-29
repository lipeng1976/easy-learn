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
 * ## 去重
 *
 * 唯一键 (student_id, dedupe_key) 在库里；这里先按 dedupe_key 查，
 * 已存在就回 `saved:false`，不覆盖、不报错 —— 重录同一篇仍保留原记录。
 */

const SUBJECTS = new Set(['英语', '语文']);
const MATERIAL_TYPES = new Set(['app', 'self']);

// 与前端 point_model.dart 的 kReadAloudTiers 必须逐字一致。
// 两份常量是刻意分开的（跨语言没有共享常量的干净办法），
// 所以必须有一条跨栈对照判据盯住它们，改一处忘了另一处会立刻红。
const TIERS = [
  { seconds: 180, multiplier: 1 },
  { seconds: 300, multiplier: 2 },
  { seconds: 600, multiplier: 4 },
];

/** 达到的最高一档倍数；没到 3 分钟返 0。 */
export function readAloudMultiplier(durationSec) {
  let m = 0;
  for (const t of TIERS) {
    if (durationSec >= t.seconds) m = t.multiplier;
  }
  return m;
}

export async function listReadAloudLogs(client, ctx) {
  const r = await client.query(
    `select * from read_aloud_log
      where student_id = any($1::text[])
      order by submitted_at desc, id`,
    [ctx.students],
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
  const points = multiplier === 0 ? 0 : basePoints * multiplier;

  const dup = await client.query(
    'select 1 from read_aloud_log where student_id = $1 and dedupe_key = $2',
    [studentId, dedupeKey],
  );
  if (dup.rows[0]) return { saved: false, points: 0 };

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
  return { saved: true, points, item: rowsToApi(r.rows)[0] };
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

