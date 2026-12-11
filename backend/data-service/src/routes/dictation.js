import { badRequest } from '../../../shared/errors.js';
import { requireInt, requireText } from '../coerce.js';
import { downloadMedia } from '../ima_openapi.js';
import {
  GRADE_OPTIONS,
  TERM_OPTIONS,
  canonicalGrade,
  readStudentGradeTerm,
  sharedConfig,
  sharedReader,
} from '../shared_ima.js';
import { parseWordlist, titleFromFileName } from '../word_import.js';
import { studentScope } from './reading.js';
import { scanSharedWordlists } from './word.js';

/**
 * 听写取词。
 *
 * ## 两条词源，两种隔离口径
 *
 * 语文走 `dictation_word`：教材课后「读读写写」是**公共只读**表（迁移 044
 * 种子），不是家庭数据，所以这里只有鉴权（受保护路由天然有），没有 student
 * 参数 —— 所有孩子看到的同一课词表一样。家长/学生选的是「第几课」。
 *
 * 英语走公共词表库 `公共词表/<年级><学期>/*.md`（2026-12-10 改）：
 * 家长不必先导入，按**学生档案年级**找到对应词表，直接从 ima MD 解析。
 * 仍然过 [studentScope]（学生角色取自己，家长必须点名且可见），
 * 再确认 mediaId 在这个孩子年级能选到的文件里，否则 A 家长能读 B 年级的词。
 * 选的是「Unit 几 + From–To」，`parseWordlist` 给每个 Unit 内从 1 起的
 * `sort_no`（见 `word_import.js`），不是整本词序。
 *
 * 🔴 Unit / From / To 都可缺：缺 Unit 取词表第一个单元（前端据此填下拉），
 * 缺 From / To 就是「整个 Unit」—— 与「不选范围 = 整单元」的产品口径一致。
 * 两个都给且 from > to 仍 400；参数校验先于读库、读 ima。
 */

/** 这个孩子能选的语文听写课文。bookKey 由客户端写死，服务端不猜。 */
export async function listChineseLessons(client, _ctx, query) {
  const bookKey = requireText(query?.bookKey, 'bookKey');
  const r = await client.query(
    `select unit_no, unit_title, count(*)::int as word_count
       from dictation_word where book_key = $1
      group by unit_no, unit_title order by unit_no`,
    [bookKey],
  );
  return {
    bookKey,
    lessons: r.rows.map((row) => ({
      unitNo: Number(row.unit_no),
      title: row.unit_title,
      wordCount: Number(row.word_count),
    })),
  };
}

/** 取一课的词语（按 sort_no 顺序，播报顺序就是这个顺序）。 */
export async function listChineseWords(client, _ctx, query) {
  const bookKey = requireText(query?.bookKey, 'bookKey');
  const unitNo = requireInt(query?.unitNo, 'unitNo');
  const r = await client.query(
    `select word, pinyin, sort_no from dictation_word
      where book_key = $1 and unit_no = $2 order by sort_no`,
    [bookKey, unitNo],
  );
  if (r.rowCount === 0) {
    return { bookKey, unitNo, title: '', words: [], available: false };
  }
  return {
    bookKey,
    unitNo,
    title: r.rows[0].unit_title ?? '',
    available: true,
    words: r.rows.map((row) => ({
      word: row.word,
      pinyin: row.pinyin ?? '',
      sortNo: Number(row.sort_no),
    })),
  };
}

/**
 * 英语：按学生档案年级，从公共词表里取一个 Unit 的词。
 *
 * 缺配置 / 没填年级 / 文件不在当前年级一律 2xx + 空词表：可选能力规矩，
 * 不弹红条、不拖垮听写入口。只有参数本身不合法才是 400。
 *
 * ## 为什么 From / To 可缺
 * 产品口径是「不选 From/To = 整个 Unit 听写」。前端还要用**同一个端点**
 * 拿到整单元的词来填两个下拉（选「从哪个词开始 / 到哪个词结束」），
 * 所以这里按「缺省即边界」处理：缺 From 从第一个词起，缺 To 到最后一个词止。
 * 顺带回传 `units` 目录，前端不必猜词表里有哪些 Unit。
 */
const MAX_WORDLIST_BYTES = 2 * 1024 * 1024;

/** 可缺省的整数：undefined / null / 空串 = 没传；其余照常校验。 */
function optionalInt(raw, field) {
  if (raw === undefined || raw === null || String(raw).trim() === '') return null;
  return requireInt(raw, field);
}

export async function listEnglishWords(client, ctx, query) {
  const studentId = studentScope(ctx, query?.studentId);
  const mediaId = requireText(query?.mediaId, 'mediaId');
  // Unit 缺省 = 词表第一个单元；From/To 缺省 = 整单元。
  const unitOrder = optionalInt(query?.unitOrder, 'unitOrder');
  const from = optionalInt(query?.from, 'from');
  const to = optionalInt(query?.to, 'to');
  if (unitOrder !== null && unitOrder < 1) throw badRequest('Unit 从 1 开始');
  if (from !== null && from < 1) throw badRequest('From 从 1 开始');
  if (to !== null && to < 1) throw badRequest('To 从 1 开始');
  if (from !== null && to !== null && from > to) throw badRequest('From 不能大于 To');

  const empty = (extra = {}) => ({
    studentId,
    mediaId,
    unitOrder: unitOrder ?? 0,
    from: from ?? 0,
    to: to ?? 0,
    units: [],
    words: [],
    available: false,
    ...extra,
  });
  const cfg = sharedConfig();
  if (!cfg.configured) {
    return empty({ configured: false, reason: 'shared_ima_unavailable', missing: cfg.missing });
  }
  const profile = await readStudentGradeTerm(client, studentId);
  const grade = canonicalGrade(profile.grade);
  const rawTerm = String(profile.term ?? '').trim();
  const term = TERM_OPTIONS.includes(rawTerm) ? rawTerm : '';
  if (!GRADE_OPTIONS.includes(grade)) {
    return empty({ configured: true, reason: 'grade_missing', grade: profile.grade, term });
  }

  const reader = sharedReader(ctx);
  let scanned;
  try {
    scanned = await scanSharedWordlists(reader, { grade, term });
  } catch (e) {
    console.error(`[dictation] 读公共词表库失败: ${e?.message ?? e}`);
    return empty({ configured: true, reason: 'ima_read_error', grade, term });
  }
  const hit = scanned.files.find((one) => one.mediaId === mediaId);
  if (!hit) return empty({ configured: true, reason: 'not_in_grade', grade, term });

  let bytes;
  try {
    ({ bytes } = await downloadMedia({
      clientId: reader.clientId,
      apiKey: reader.apiKey,
      fetchImpl: ctx?.fetchImpl,
      kbId: reader.kbId,
      mediaId,
      maxBytes: MAX_WORDLIST_BYTES,
    }));
  } catch (e) {
    console.error(`[dictation] 读公共词表失败: ${e?.message ?? e}`);
    return empty({ configured: true, reason: 'ima_read_error', grade, term });
  }

  const parsed = parseWordlist(bytes.toString('utf8'), {
    title: titleFromFileName(hit.fileName, '未命名词表'),
  });
  const units = parsed.units.map((one) => ({
    unitOrder: one.unitOrder,
    unit: one.unit ?? '',
    wordCount: one.entries.length,
  }));
  const unit = unitOrder === null
    ? parsed.units[0]
    : parsed.units.find((one) => one.unitOrder === unitOrder);
  const entries = [...(unit?.entries ?? [])].sort((a, b) => a.sortNo - b.sortNo);
  // 缺省即边界：不选 From 从第一个词起，不选 To 到最后一个词止。
  const lowest = from ?? entries[0]?.sortNo ?? 0;
  const highest = to ?? entries[entries.length - 1]?.sortNo ?? 0;
  const words = entries
    .filter((entry) => entry.sortNo >= lowest && entry.sortNo <= highest)
    .map((entry) => ({
      word: entry.word,
      pinyin: entry.phonetic ?? '',
      sortNo: entry.sortNo,
    }));
  return {
    configured: true,
    studentId,
    mediaId,
    title: parsed.title,
    grade,
    term,
    unitOrder: unit?.unitOrder ?? unitOrder ?? 0,
    unit: unit?.unit ?? '',
    from: lowest,
    to: highest,
    units,
    words,
    available: words.length > 0,
  };
}
