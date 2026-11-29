import { randomUUID } from 'node:crypto';

import { badRequest } from '../../../shared/errors.js';
import { requireText, toText } from '../coerce.js';
import { IMA_MEDIA_TYPE_MARKDOWN, downloadMedia } from '../ima_openapi.js';
import { parseBook } from '../reading_import.js';
import { parseChineseReadingOrSingle } from '../chinese_reading_import.js';
import {
  findFolderByPath, listAllEntries, resolveReaderContext, studentScope,
} from './reading.js';

/**
 * 朗读素材：ima md → 一篇篇可朗读的短文。
 *
 * ## 英语 / 语文两套解析器互斥
 *
 * 英语复用 `parseBook`（认 `Lesson N`），语文用 `parseChineseReadingOrSingle`
 * （认 `第 N 课`，整篇无标题时当第 1 课）。互不替代 —— 与教材 / 词表同理。
 *
 * ## ima 是可选能力
 *
 * 没开通 / 目录不存在时一律 2xx 空列表，**不抛错、不弹红条**；
 * 只有家长明确点「导入」且确实不可用时才回一句能照做的说明。
 */

const FOLDERS = {
  '英语': ['教学资料', 'English'],
  '语文': ['教学资料', '语文'],
};
const MAX_MATERIAL_BYTES = 20 * 1024 * 1024;
const SUBJECTS = new Set(Object.keys(FOLDERS));

function toMaterial(row) {
  return {
    id: row.id,
    subject: row.subject,
    title: row.title,
    lessonNo: Number(row.lesson_no ?? 1),
    body: row.body,
    charCount: Number(row.char_count ?? 0),
    sourcePath: row.source_path,
  };
}

/** 可导入的素材：按学科列对应 ima 目录下的 md 文件。 */
export async function listAvailableMaterials(client, ctx, query) {
  const studentId = studentScope(ctx, query?.studentId);
  const subject = String(toText(query?.subject) ?? '英语').trim();
  if (!SUBJECTS.has(subject)) throw badRequest('subject 只能是 英语/语文');
  const folderPath = FOLDERS[subject].join('/');

  const reader = await resolveReaderContext(client, ctx, studentId);
  if (!reader) return { connected: false, folderPath, subject, items: [], reason: 'ima_unavailable' };

  try {
    const folder = await findFolderByPath(reader, FOLDERS[subject]);
    if (!folder) return { connected: true, folderPath, subject, items: [] };
    const entries = await listAllEntries(reader, { kbId: reader.kbId, folderId: folder.media_id });
    const imported = await client.query(
      `select source_media_id, count(*)::int as lessons
         from read_aloud_material
        where student_id = $1 and source_media_id <> ''
        group by source_media_id`,
      [studentId],
    );
    const byMedia = new Map(imported.rows.map((r) => [r.source_media_id, Number(r.lessons)]));
    const items = entries
      .filter((m) => Number(m.media_type ?? m.mediaType) === IMA_MEDIA_TYPE_MARKDOWN)
      .map((m) => ({
        mediaId: m.media_id,
        fileName: m.title ?? '',
        title: String(m.title ?? '').replace(/\.(md|markdown)$/i, ''),
        importedLessonCount: byMedia.get(m.media_id) ?? 0,
      }));
    return { connected: true, folderPath, subject, items };
  } catch (e) {
    console.error(`[read-aloud] 读 ima 目录失败（按这次没读到处理）: ${e?.message ?? e}`);
    return { connected: true, folderPath, subject, items: [], reason: 'ima_read_error' };
  }
}

/** 导入一篇素材：下载 md → 按学科解析成课 → 落库。同一 mediaId 幂等。 */
export async function importMaterial(client, ctx, body) {
  const studentId = studentScope(ctx, body?.studentId);
  const subject = String(toText(body?.subject) ?? '英语').trim();
  if (!SUBJECTS.has(subject)) throw badRequest('subject 只能是 英语/语文');
  const mediaId = requireText(body?.mediaId, 'mediaId');

  const existing = await client.query(
    `select count(*)::int as n from read_aloud_material
      where student_id = $1 and source_media_id = $2`,
    [studentId, mediaId],
  );
  if (Number(existing.rows[0]?.n ?? 0) > 0) {
    return { imported: false, lessons: 0 };
  }

  const reader = await resolveReaderContext(client, ctx, studentId);
  if (!reader) {
    throw badRequest('当前没有可用的 ima 知识库，暂时不能导入新素材；已经导入的素材照常可以朗读。');
  }

  const fileName = String(toText(body?.fileName) ?? 'material.md').trim() || 'material.md';
  const { bytes } = await downloadMedia({
    clientId: reader.clientId,
    apiKey: reader.apiKey,
    fetchImpl: ctx.fetchImpl,
    kbId: reader.kbId,
    mediaId,
    maxBytes: MAX_MATERIAL_BYTES,
  });
  const markdown = bytes.toString('utf8');
  const title = String(toText(body?.title) ?? '').trim()
    || fileName.replace(/\.(md|markdown)$/i, '');

  const lessons = subject === '英语'
    ? parseBook(markdown, { title }).lessons.map((l) => ({
        lessonNo: l.lessonNo,
        title: l.title || `Lesson ${l.lessonNo}`,
        body: [l.body, l.translation].filter(Boolean).join('\n\n'),
      }))
    : parseChineseReadingOrSingle(markdown, title);

  if (lessons.length === 0) {
    throw badRequest('这份文件里没有识别到可朗读的内容。');
  }

  const payload = lessons.map((l) => ({
    id: `ram_${randomUUID()}`,
    subject,
    title: l.title,
    body: l.body,
    lesson_no: l.lessonNo,
    char_count: l.body.replace(/\s/g, '').length,
    source_media_id: mediaId,
    source_path: `${FOLDERS[subject].join('/')}/${fileName}`,
  }));
  await client.query(
    `insert into read_aloud_material
       (id, student_id, subject, title, source, source_media_id, source_path,
        lesson_no, body, char_count)
     select x.id, $1, x.subject, x.title, 'ima', x.source_media_id, x.source_path,
            x.lesson_no, x.body, x.char_count
       from jsonb_to_recordset($2::jsonb) as x(
         id text, subject text, title text, body text, lesson_no int,
         char_count int, source_media_id text, source_path text
       )`,
    [studentId, JSON.stringify(payload)],
  );
  return { imported: true, lessons: lessons.length };
}

/** 已导入的素材列表（学生朗读页选素材用）。 */
export async function listMaterials(client, ctx, query) {
  const studentId = studentScope(ctx, query?.studentId);
  const subject = String(toText(query?.subject) ?? '').trim();
  const r = await client.query(
    `select * from read_aloud_material
      where student_id = $1 and ($2::text = '' or subject = $2)
      order by subject, lesson_no, title`,
    [studentId, subject],
  );
  return { items: r.rows.map(toMaterial) };
}
