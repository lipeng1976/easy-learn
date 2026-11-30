/**
 * 系统公共 ima：教材 / 词表的**系统级**来源。
 *
 * ## 为什么要把 ima 分成两半
 *
 * 教材是按教学大纲走的公共资产：人教版七上数学，全国孩子用的都是同一本。
 * 原来每个家庭各自往自己的 ima 里传一份，带来两个真问题：
 *   ① 家长要自己找骨架 MD、自己整理章节 —— 绝大多数人做不到；
 *   ② 没开通 ima 的学生（11-08 起明确定为可选能力）**完全没有教材可用**，
 *      只能手填知识点。
 *
 * 所以教材 / 词表改从「公共 ima」读；错题档案、英语阅读、朗读素材这些
 * **属于某个孩子**的东西，仍然留在学生私有 ima。
 *
 * ## 配置：环境变量，不读库
 *
 * 三个键放在服务端 env（本机是 `D:\easy_learn_home\config\local.env`）：
 *   `IMA_SHARED_CLIENTID` / `IMA_SHARED_APIKEY` / `IMA_SHARED_KB_ID`
 *
 * **刻意不读 `ima_credential` 表**，哪怕当下两者指的是同一个 ima 账号。
 * 一旦公共库依赖「某个家长填的凭证」，那个家长断开 ima 就会让全校教材消失，
 * 而症状是「昨天还能选教材，今天书全没了」。配置独立，将来拆成独立账号时
 * 只改 env，代码与目录一个字不用动。
 *
 * ## 缺配置不是错误
 *
 * 与 11-07 的 ima 硬规矩同口径：缺任一个键 ⇒ `configured:false`，端点回
 * 2xx + `reason:'shared_ima_unavailable'`，家长端不显示入口、手填范围照常。
 * 只有运维主动查状态时才需要知道缺的是哪个键。
 *
 * ## 目录名只认白名单
 *
 * `公共教材/<年级><学期>/<学科>/`，年级学期目录只接受 24 个规范值
 * （`一年级上` … `高三下`）。**不做正则解析**：`七年级上册` / `7上` / `2026秋`
 * 这类写法一律判「未识别」并回报合法值列表，让建目录的人改对，而不是猜一个
 * 看起来对的结果 —— 猜错的后果是把七上的题给初二做，而界面上完全看不出异常。
 *
 * 年级词与前端 `frontend/lib/constants/grades.dart` 的 `kGradeOptions` 同源；
 * `test/shared-ima.test.js` 有一条跨栈对照判据盯着两处不许漂。
 */

/** 公共教材根目录（ima 顶层，与 `教学资料/` 平级）。 */
export const SHARED_TEXTBOOK_ROOT = ['公共教材'];

/** 公共词表根目录。 */
export const SHARED_WORDLIST_ROOT = ['公共词表'];

/** 年级规范词 —— 与 Dart `kGradeOptions` 逐字一致、顺序一致。 */
export const GRADE_OPTIONS = [
  '一年级',
  '二年级',
  '三年级',
  '四年级',
  '五年级',
  '六年级',
  '初一',
  '初二',
  '初三',
  '高一',
  '高二',
  '高三',
];

/** 学期只有两档 —— 与 Dart `kTermOptions` 一致。 */
export const TERM_OPTIONS = ['上', '下'];

/**
 * 同一年级的别名 → 规范值。
 *
 * 只用于**学生档案里的年级**（老数据可能写着「七年级」）。目录名不走别名：
 * 公共库是系统资产，目录必须按规范词建，否则「这个目录到底算不算教材」
 * 就变成了两个判断标准。
 */
export const GRADE_ALIASES = {
  七年级: '初一',
  '7年级': '初一',
  八年级: '初二',
  '8年级': '初二',
  九年级: '初三',
  '9年级': '初三',
};

/** 24 个合法目录名 → `{grade, term}`。 */
export const GRADE_TERM_DIRS = new Map(
  GRADE_OPTIONS.flatMap((grade) =>
    TERM_OPTIONS.map((term) => [`${grade}${term}`, { grade, term }]),
  ),
);

/**
 * 目录名 → `{grade, term}`；不是合法目录名返回 `null`。
 *
 * 只 trim，不做任何模糊匹配 —— 见文件头「目录名只认白名单」。
 */
export function parseGradeTermDir(raw) {
  const name = String(raw ?? '').trim();
  if (name === '') return null;
  return GRADE_TERM_DIRS.get(name) ?? null;
}

/** 学生档案里的年级归一（别名 → 规范值）。认不出来的原样返回。 */
export function canonicalGrade(raw) {
  const grade = String(raw ?? '').trim();
  if (grade === '') return '';
  return GRADE_ALIASES[grade] ?? grade;
}

/**
 * 学生的当前年级学期。
 *
 * 公共资产（教材 / 词表）都是**按学生年级**取的，而年级只能来自档案 ——
 * 客户端传什么都不采纳（否则改一个请求参数就能把高三的书配给一年级）。
 *
 * 读不到（表结构异常 / RLS）当「没填年级」，让上层明确提示去填，
 * 而不是静默挑一本书。
 */
export async function readStudentGradeTerm(client, studentId) {
  try {
    const r = await client.query('select grade, term from app_user where id = $1', [studentId]);
    return {
      grade: String(r.rows[0]?.grade ?? ''),
      term: String(r.rows[0]?.term ?? ''),
    };
  } catch (e) {
    console.error(`[shared-ima] 学生档案读不到: ${e?.message ?? e}`);
    return { grade: '', term: '' };
  }
}

/**
 * 读公共 ima 配置。
 *
 * 不抛错：缺键时把缺的名字放进 `missing`，交给调用方决定说什么。
 * 这是部署缺口，不是用户操作错误，所以不走 ApiError。
 *
 * @param {Record<string,string|undefined>} env
 */
export function sharedConfig(env = process.env) {
  const pick = (key) => String(env?.[key] ?? '').trim();
  const clientId = pick('IMA_SHARED_CLIENTID');
  const apiKey = pick('IMA_SHARED_APIKEY');
  const kbId = pick('IMA_SHARED_KB_ID');

  const missing = [];
  if (!clientId) missing.push('IMA_SHARED_CLIENTID');
  if (!apiKey) missing.push('IMA_SHARED_APIKEY');
  if (!kbId) missing.push('IMA_SHARED_KB_ID');

  return { clientId, apiKey, kbId, missing, configured: missing.length === 0 };
}

/**
 * 公共 ima 的 reader 上下文，与 `routes/reading.js` 的 `resolveReaderContext`
 * **同构**，所以 `findFolderByPath` / `listAllEntries` / `downloadMedia`
 * 一个都不用改就能用在一个公共库上。
 *
 * 未配置返回 `null`（调用方按「没有公共库」降级）。
 */
export function sharedReader(ctx, env = process.env) {
  const cfg = sharedConfig(env);
  if (!cfg.configured) return null;
  return {
    clientId: cfg.clientId,
    apiKey: cfg.apiKey,
    kbId: cfg.kbId,
    // 生产是全局 fetch；测试注入假实现。
    fetchImpl: ctx?.fetchImpl,
    shared: true,
  };
}

/**
 * 公共库里「原始导入全文」的命名特征：`NN_学科_…`（如 `02_数学_七年级上册_人教版.md`）。
 *
 * 这批文件没有 `考点：` 行，导入后会把「组建合作团队 / 方案构思」这类排版标题
 * 当成知识点出题，而界面上完全看不出异常。ima 又没有删除/覆盖能力 —— 提炼好的
 * 骨架传上去会和原文并存，家长会挑到全文那本。
 *
 * 所以按文件名分流：**带 `NN_` 前缀的一律不出现在公共库列表里**，
 * 骨架用无前缀的 `学科_…`。规则单点定义在这里，教材与词表共用，
 * 导入接口也走同一套扫描 —— 列表挡住的书，直接调接口也导不进来。
 *
 * 代价是命名约定：往公共库放骨架时不要带编号前缀。写在设计文档里。
 */
export function isRawFullText(fileName) {
  return /^\d{1,2}_/.test(String(fileName ?? '').trim());
}
