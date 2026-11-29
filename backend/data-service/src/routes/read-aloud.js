import { badRequest } from '../../../shared/errors.js';
import { requireVisibleStudent } from '../auth.js';
import { rowsToApi } from '../mapper.js';
import { toInt, toText, toTs, requireText } from '../coerce.js';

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

  const r = await client.query(
    `insert into read_aloud_log
       (id, student_id, subject, material_type, material_id, material_title,
        duration_sec, audio_path, base_points, points, started_at, submitted_at, dedupe_key)
     values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,now(),$12)
     returning *`,
    [
      String(requireText(body?.id, 'id') ?? '').trim(),
      studentId,
      subject,
      materialType,
      String(toText(body?.materialId) ?? ''),
      String(toText(body?.materialTitle) ?? '自备素材'),
      durationSec,
      // 不接收客户端传来的本地路径。
      '',
      basePoints,
      points,
      toTs(body?.startedAt),
      dedupeKey,
    ],
  );
  return { saved: true, points, item: rowsToApi(r.rows)[0] };
}

