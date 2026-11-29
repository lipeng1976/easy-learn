/**
 * 把语文朗读素材 MD 切成「课」。
 *
 * ## 为什么不复用英语的 parseBook
 *
 * 英语那套认 `Lesson N` + 固定的「美文赏析 / 词汇详解 / 参考阅读」三段，
 * 语文素材没有这套结构 —— 硬套的结果是「识别到 0 课」，而导入接口
 * 会明确拒绝，家长看到的是「文件有内容却导不进来」。两套解析器互不替代
 * （与教材 / 词表那两套同理）。
 *
 * ## 标题口径
 *
 * 只认 `第 N 课` / `第N课` / `第 N 篇`，任意层级 `#`。层级不参与判断 ——
 * MinerU 转出来的标题层级会漂移（英语那边已经栽过一次）。
 * 切不出任何课返回空数组，由调用方明确拒绝，绝不存 0 课的空素材。
 *
 * 纯函数，不碰 DB、不碰网络，判据可毫秒级跑完。
 */

const LESSON_HEADING = /^#{0,6}\s*第\s*(\d+)\s*[课篇]\s*(.*)$/;
const ANY_HEADING = /^#{1,6}\s*(.*)$/;

/** 剥掉 base64 / 外链图片（MinerU 会塞大量装饰图）。 */
export function stripImages(markdown) {
  return String(markdown ?? '').replace(/!\[[^\]]*\]\([^)]*\)/g, '');
}

/**
 * 切成 `{ lessonNo, title, body, charCount }[]`。
 * body 为空的课保留但 `charCount=0`，由调用方决定跳过还是保留。
 */
export function parseChineseReading(markdown) {
  const lines = stripImages(markdown).split(/\r?\n/);
  const lessons = [];
  let current = null;

  for (const raw of lines) {
    const line = raw.trim();
    const m = LESSON_HEADING.exec(line);
    if (m) {
      if (current) lessons.push(current);
      const rest = String(m[2] ?? '').trim();
      current = {
        lessonNo: Number(m[1]),
        title: rest || `第${m[1]}课`,
        body: '',
        charCount: 0,
      };
      continue;
    }
    if (!current) continue;
    // 课内的 `#` 小标题保留成正文的一行，让朗读时有个停顿点。
    const heading = ANY_HEADING.exec(line);
    current.lines ??= [];
    current.lines.push(heading ? heading[1] : line);
  }
  if (current) lessons.push(current);

  return lessons.map((l) => {
    const body = (l.lines ?? []).join('\n').trim();
    return {
      lessonNo: l.lessonNo,
      title: l.title,
      body,
      charCount: body.replace(/\s/g, '').length,
    };
  });
}

/** 单篇素材（没有 `第 N 课` 标题）也可以朗读：整篇当第 1 课。 */
export function parseChineseReadingOrSingle(markdown, fallbackTitle) {
  const lessons = parseChineseReading(markdown);
  if (lessons.length > 0) return lessons;
  const body = stripImages(markdown).trim();
  if (!body) return [];
  return [{
    lessonNo: 1,
    title: fallbackTitle || '朗读素材',
    body,
    charCount: body.replace(/\s/g, '').length,
  }];
}
