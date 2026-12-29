/**
 * 全量工程静态自检 —— 用法：npm run verify
 *
 * 不连数据库、不跑 Flutter、不替代端到端探针。
 * 挡的是「静默失败」：漏文件、禁入项混进仓库、密钥字面量、
 * 绝对路径混进生产代码/SQL、文件被 .gitignore 吃掉导致入库漏件。
 *
 * 口径：迁入的全量业务源码是**当前真值**，docs/baseline/ 是整理版基线快照。
 * 两者规范不同，检查范围按目录区分，见 docs/migration.md。
 */

import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const failures = [];
const passes = [];
const warnings = [];
const rel = (f) => path.relative(ROOT, f).split(path.sep).join('/');
const read = (f) => fs.readFileSync(f, 'utf8');

const SKIP_DIRS = new Set(['.git', 'node_modules']);
function walk(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (SKIP_DIRS.has(entry.name)) continue;
    const absolute = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(absolute, out);
    else if (entry.isFile()) out.push(absolute);
  }
  return out;
}

const allFiles = walk(ROOT);
const rels = allFiles.map(rel);
const countIn = (prefix) => rels.filter((r) => r.startsWith(`${prefix}/`)).length;

// 磁盘上「存在」与「会入库」是两件事。Flutter 构建会在 frontend/build/、
// frontend/.dart_tool/ 下生成上千个文件，签名材料也刻意放在 android/ 下但不入库。
// 禁入项 / 大文件 / 代码扫描必须以**会入库的文件**为准，否则每次打完包自检都变红，
//  red 到最后大家就会习惯性忽略它 —— 那才是真正的静默失败。
// 判据仍然有效：没被 git 忽略的密钥 / 构建产物照样会被下面的禁入项抓住。
function gitIgnored(paths) {
  if (!fs.existsSync(path.join(ROOT, '.git')) || paths.length === 0) return new Set();
  const out = new Set();
  // 分批：一次塞上万个路径时 git 会超出参数上限报错，
  // 那时若把错误当「没有忽略项」，被忽略的构建产物会被当成入库文件，
  // 自检变红但真正原因被埋住 —— 正是这类「静默失败」要防的。
  const BATCH = 500;
  for (let i = 0; i < paths.length; i += BATCH) {
    const slice = paths.slice(i, i + BATCH);
    try {
      const stdout = execFileSync('git', ['check-ignore', '--no-index', '-z', '--stdin'], {
        cwd: ROOT,
        input: Buffer.from(`${slice.join('\0')}\0`),
        encoding: 'utf8',
      });
      for (const p of String(stdout).split('\0').filter(Boolean)) {
        out.add(p.replace(/\\/g, '/'));
      }
    } catch (err) {
      // 退出码 1 = 这一批没有任何文件被忽略（正常结果）。
      if (err.status === 1) continue;
      failures.push(`git check-ignore 执行失败：${String(err.stderr ?? err.message).split('\n')[0]}`);
      return new Set();
    }
  }
  return out;
}
const ignoredAll = gitIgnored(rels);
const deliverables = rels.filter((r) => !ignoredAll.has(r));
const deliverableFiles = allFiles.filter((f) => !ignoredAll.has(rel(f)));

// 这些是 dev:stack / PG / Flutter 构建运行期生成的本机数据，本来就该被忽略；
// 把它们送进第 10 条的入库检查会把「正常运行」误报成「交付文件漏入库」。
const runtimeArtifact = (r) => r === '.dev-credentials.json'
  || r.startsWith('.pgdata') || r.startsWith('var/') || r.startsWith('logs/')
  || r.startsWith('frontend/build/') || r.startsWith('frontend/.dart_tool/')
  || r.startsWith('frontend/android/.gradle/') || r.startsWith('frontend/ios/Flutter/');
const checkIgnoreCandidates = rels.filter((r) => !runtimeArtifact(r));

// ── 1. 全量源码规模（用下限，新增文件不会误报，漏文件会报）────────────────
const SCALE = [
  ['frontend/lib', 277, '前端业务源码'],
  ['frontend/test', 175, '前端测试'],
  ['backend/shared', 6, 'shared 层'],
  ['backend/data-service/src', 53, '数据服务源码'],
  ['backend/data-service/scripts', 51, '数据服务脚本'],
  ['backend/data-service/test', 31, '数据服务契约测试'],
  ['backend/ai-gateway/src', 23, 'AI 网关源码'],
  ['backend/ai-gateway/test', 16, 'AI 网关契约测试'],
  ['backend/ai-gateway/scripts', 23, 'AI 网关脚本'],
  ['backend/ai-gateway/examples', 2, 'AI 网关示例'],
  ['db/migrations', 29, '增量迁移 SQL'],
  ['docs/baseline', 59, '整理版基线快照'],
];
const short = [];
for (const [dir, min, label] of SCALE) {
  const n = countIn(dir);
  if (n < min) short.push(`${label} ${dir}: ${n} < ${min}`);
}
if (short.length) failures.push(`源码规模不足：\n    ${short.join('\n    ')}`);
else passes.push(`全量源码规模达标（lib ${countIn('frontend/lib')} / test ${countIn('frontend/test')} / migrations ${countIn('db/migrations')}）`);

// ── 2. 关键文件 ─────────────────────────────────────────────────────────
const REQUIRED = [
  'README.md', '.env.example', '.gitignore', 'package.json',
  'frontend/pubspec.yaml', 'frontend/pubspec.lock', 'frontend/analysis_options.yaml',
  'frontend/lib/main.dart', 'frontend/lib/app.dart',
  'frontend/lib/services/database_service.dart',
  'frontend/lib/services/cloud_runtime.dart',
  'frontend/android/settings.gradle.kts',
  'backend/shared/env.js', 'backend/shared/token.js',
  'backend/data-service/index.cjs', 'backend/data-service/src/app.js',
  'backend/data-service/src/dev-server.js', 'backend/data-service/src/db.js',
  'backend/data-service/scripts/dev-stack.mjs',
  'backend/data-service/test/contract.test.js',
  'backend/data-service/test/runner-list.test.js',
  'backend/ai-gateway/index.cjs', 'backend/ai-gateway/src/dev-server.js',
  'backend/ai-gateway/src/prompts.js', 'backend/ai-gateway/test/contract.test.js',
  'db/migrations/001_schema.sql', 'db/migrations/029_book_grade_term.sql',
  'docs/README.md', 'docs/migration.md', 'docs/DETAIL.md',
  'scripts/verify.mjs', 'docs/baseline/README.md',
  'docs/baseline/backend/shared/paths.js',
];
const missing = REQUIRED.filter((f) => !fs.existsSync(path.join(ROOT, f)));
if (missing.length) failures.push(`缺少关键文件：${missing.join(', ')}`);
else passes.push(`关键文件齐全（${REQUIRED.length} 个）`);

// 每个交付文件都必须是完整内容，不允许「...省略」占位。
const placeholders = allFiles
  .filter((f) => /\.(js|mjs|cjs|dart|sql|md|yaml|json)$/.test(f))
  .filter((f) => /(\/\/|#|--)\s*\.\.\.\s*(省略|其余|下同|snip)/i.test(read(f)));
if (placeholders.length) failures.push(`存在省略占位：${placeholders.map(rel).join(', ')}`);
else passes.push('无「...省略」占位片段');

// ── 3. 禁入项（★ 迁移时最容易 cp -r 带进来的东西）────────────────────────
const BANNED = [
  [/\.env\.prod/i, '真实生产 env'],
  [/\.env\.local$/i, '本机 env'],
  [/\.env\.volc/i, '厂商 env'],
  [/^s\.yaml$/i, 'FC3 部署配置（含密钥）'],
  [/key\.properties$/i, 'Android 签名配置'],
  [/local\.properties$/i, '本机 SDK 路径'],
  [/\.apk$/i, 'APK'],
  [/\.(p12|jks|keystore)$/i, '签名密钥'],
  [/\.(db|sqlite|sqlite3)$/i, '数据库快照'],
  [/\.log$/i, '日志'],
  [/\.iml$/i, 'IDE 配置'],
  [/(^|\/)node_modules\//, '依赖目录'],
  [/(^|\/)build\//, '构建产物'],
  [/(^|\/)ephemeral\//, 'Flutter 临时产物'],
  [/\.pgdata/i, '本地 PG 数据目录'],
  [/(^|\/)site(-old-[^/]*)?\//, 'Web 发布产物'],
];
const bannedHits = [];
for (const r of deliverables) {
  for (const [pattern, label] of BANNED) {
    if (pattern.test(r)) bannedHits.push(`${r}（${label}）`);
  }
}
if (bannedHits.length) failures.push(`禁入项混进仓库：${bannedHits.slice(0, 12).join(', ')}${bannedHits.length > 12 ? ` …共 ${bannedHits.length} 项` : ''}`);
else passes.push(`无禁入项（密钥 / APK / 数据库 / 日志 / 构建产物；磁盘上另有 ${rels.length - deliverables.length} 个被 git 忽略的本机产物）`);

// 单文件体积：源码仓库不该出现 >5MB 的二进制。
const bigFiles = deliverableFiles
  .filter((f) => fs.statSync(f).size > 5 * 1024 * 1024)
  .map((f) => `${rel(f)} ${(fs.statSync(f).size / 1024 / 1024).toFixed(1)}MB`);
if (bigFiles.length) failures.push(`超大文件：${bigFiles.join(', ')}`);
else passes.push('无 >5MB 的大文件');

// ── 4. JS / CJS 语法（全量）─────────────────────────────────────────────
const jsFiles = deliverableFiles.filter((f) => /\.(js|mjs|cjs)$/.test(f));
const syntaxErrors = [];
for (const f of jsFiles) {
  try {
    execFileSync(process.execPath, ['--check', f], { stdio: 'pipe' });
  } catch (err) {
    syntaxErrors.push(`${rel(f)}: ${String(err.stderr ?? err.message).split('\n')[0]}`);
  }
}
if (syntaxErrors.length) failures.push(`语法错误：\n    ${syntaxErrors.join('\n    ')}`);
else passes.push(`JS 语法检查通过（${jsFiles.length} 个文件）`);

// ── 5. 密钥字面量（生产密钥形式）─────────────────────────────────────────
const secretPattern = /(sk-[A-Za-z0-9]{16,}|AKID[A-Za-z0-9]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)/;
const codeFiles = deliverableFiles.filter((f) => /\.(js|mjs|cjs|dart|sql|json|yaml)$/.test(f));
const secretHits = codeFiles.filter((f) => secretPattern.test(read(f)));
if (secretHits.length) failures.push(`疑似硬编码生产密钥：${secretHits.map(rel).join(', ')}`);
else passes.push('无生产密钥字面量');

// ── 6. 绝对路径：只查生产代码与 SQL ───────────────────────────────────────
// 探针/运维脚本里保留本机绝对路径作为默认值，属既有事实，见 docs/migration.md。
// 测试里的反例字面量必须保留，否则判据无法证伪。
const absPathPattern = /(['"`])(?:[A-Za-z]:[\\/]|\/var\/|\/home\/|\/Users\/)/;
const prodFiles = codeFiles.filter((f) => {
  const r = rel(f);
  return !r.startsWith('docs/baseline/')
    && !r.includes('/test/')
    && !r.startsWith('scripts/')
    && !r.startsWith('backend/scripts/')
    && !r.includes('/scripts/');
});
// 逐行判断：注释/文档字符串里的路径示例不是硬编码；
// `process.env.SystemRoot ?? 'C:\Windows'` 是 Windows 系统目录兜底，不是业务根目录。
function hasAbsPathInCode(file) {
  return read(file).split(/\r?\n/).some((line) => {
    const trimmed = line.trim();
    if (/^(\/\/|\*|#|--)/.test(trimmed)) return false;
    if (/process\.env\.SystemRoot\s*\?\?/.test(trimmed)) return false;
    return absPathPattern.test(line);
  });
}
const absHits = prodFiles.filter(hasAbsPathInCode);
if (absHits.length) failures.push(`生产代码/SQL 中出现绝对路径字面量：${absHits.map(rel).join(', ')}`);
else passes.push('生产代码与 SQL 中无硬编码绝对路径（注释示例 / 系统目录兜底 / 脚本默认值 / 测试反例除外）');

// ── 7. .env.example 只放占位符 ───────────────────────────────────────────
const envExample = read(path.join(ROOT, '.env.example'));
const badEnvLines = envExample.split(/\r?\n/)
  .filter((line) => /^[A-Z][A-Z0-9_]*=/.test(line))
  .filter((line) => /(KEY|SECRET|PASSWORD|TOKEN)/i.test(line.split('=')[0]))
  .filter((line) => {
    const value = line.slice(line.indexOf('=') + 1).trim();
    return value !== '' && !value.includes('CHANGE_ME');
  });
if (badEnvLines.length) failures.push(`.env.example 含非占位值：${badEnvLines.join(' | ')}`);
else passes.push('.env.example 全部为占位符');

// ── 8. 迁移文件序列 001~047 齐全 ─────────────────────────────────────────
// 031 行为扣分配置表、032 朗读打卡记录、033 朗读素材、034 录音播放类型、
// 035 撤掉「同一天同一篇只能一条」的唯一约束、036 教师班级与作业分享、
// 037 8 位班级号/任课老师/当天作业完成情况、038 班级公告、039 班级内学号、
// 040 班级入班认证开关与待审名单受控函数、041 公告有效期、
// 042 一条班级分享带多份作业项、043 花名册受控函数多放行 gender、
// 044 听写词库（语文课后「读读写写」公共只读表）、045 英语阅读知识点、
// 046 萌宠状态（pet_state）、047 萌宠技能视频（pet_skill_video）。
// 上限必须跟着最新迁移走；只盯 001~029 的话，漏掉新迁移也全绿。
const migrationNames = fs.readdirSync(path.join(ROOT, 'db/migrations'))
  .filter((f) => f.endsWith('.sql')).sort().map((f) => f.slice(0, 3));
const expected = Array.from({ length: 47 }, (_, i) => String(i + 1).padStart(3, '0'));
const missingSeq = expected.filter((n) => !migrationNames.includes(n));
if (missingSeq.length) failures.push(`增量迁移缺号：${missingSeq.join(', ')}`);
else passes.push('db/migrations 001~047 序列完整');

// ── 9. 凭据字面量：禁止任何「可用的」口令 / 密钥硬编码 ───────────────────
// 11-21 已收敛：SQL 口令由运行期 set_config 注入；开发栈凭据随机生成并持久化；
// 三个历史弱值只保留为**黑名单**（拒绝把它们粘进生产配置），不再当凭据用。
// 判据只禁三种「把值当凭据用」的写法，黑名单集合 / 注释 / 测试断言不命中。
const weakDefaults = [
  /\?\?\s*['"]dev-stack-secret-not-for-production['"]/,      // 会话密钥默认值
  /password:\s*['"]app_(?:rls|auth)_local_dev['"]/,          // 本机组态默认值
];
const credHits = [];
// a) 迁移 SQL 一律由 set_config 取口令，不得含任何 PASSWORD 字面量。
//    运维脚本里 `ALTER ROLE ... PASSWORD '<强口令>'` 是给人的示例，不在扫描范围。
for (const f of codeFiles.filter((f) => {
  const r = rel(f);
  return r.startsWith('db/migrations/') && r.endsWith('.sql');
})) {
  read(f).split(/\r?\n/).forEach((line, i) => {
    if (/PASSWORD\s+'/i.test(line)) credHits.push(`${rel(f)}:${i + 1}`);
  });
}
// b) 三个历史弱值不许再被当作运行期默认值；黑名单集合 / 注释 / 测试断言放行。
for (const f of codeFiles) {
  const r = rel(f);
  if (r.startsWith('docs/baseline/') || r.includes('/test/')) continue;
  read(f).split(/\r?\n/).forEach((line, i) => {
    if (/^(\/\/|\*|#|--)/.test(line.trim())) return;
    if (weakDefaults.some((p) => p.test(line))) credHits.push(`${r}:${i + 1}`);
  });
}
if (credHits.length) failures.push(`代码/SQL 里仍有可用的凭据字面量：${credHits.join(', ')}`);
else passes.push('无硬编码凭据（口令运行期注入；历史弱值仅作黑名单）');

// ── 10. 入库完整性：交付文件不得被 .gitignore 误忽略 ─────────────────────
// 「文件在磁盘上」≠「会进版本库」。11-21 曾因 backend/.gitignore 的 storage/
// 连带忽略 src/storage/ 源码目录，exist 检查全绿但入库漏文件。
if (fs.existsSync(path.join(ROOT, '.git'))) {
  const ignored = checkIgnoreCandidates.filter((r) => ignoredAll.has(r));
  const badIgnored = ignored.filter((p) => /\.(js|mjs|cjs|dart|sql|md|yaml|json)$/.test(p));
  if (badIgnored.length) failures.push(`交付文件被 .gitignore 忽略，将漏入库：${badIgnored.slice(0, 10).join(', ')}`);
  else passes.push('全部交付文件可被 git 跟踪（无 .gitignore 误伤）');
} else {
  passes.push('git 可入库检查（尚未 git init，跳过）');
}

// ── 11. 班级页 UI 契约（改版后入口不能悄悄退回旧位置） ───────────────────
// 这些是「按钮点了才发现没有」的那类问题：代码能编译、测试能过，
// 但入口藏在别处/筛选档位没了，用户只会说「没地方看」。
const teacherPageSrc = read(path.join(ROOT, 'frontend/lib/pages/teacher/teacher_home_page.dart'));
const profilePageSrc = read(path.join(ROOT, 'frontend/lib/pages/shared/profile_page.dart'));
const studentClassSrc = read(path.join(ROOT, 'frontend/lib/pages/student/classroom_tab.dart'));
const rosterTableSrc = read(path.join(ROOT, 'frontend/lib/widgets/roster_table.dart'));
const bindingPageSrc = read(path.join(ROOT, 'frontend/lib/pages/shared/binding_page.dart'));
const classJoinCardSrc = read(path.join(ROOT, 'frontend/lib/widgets/class_join_card.dart'));
const uiContracts = [
  [!teacherPageSrc.includes("const Text('加入其他班级'"), '教师班级主页不常驻「加入其他班级」'],
  // 2026-12-03：学生入口搬到「伴学结伴」，老师仍留在个人信息页。
  // 两条分开断言 —— 合成一条的话，学生入口跑回个人信息页也能全绿。
  [profilePageSrc.includes("ClassJoinCard(role: 'teacher')")
    && !profilePageSrc.includes("ClassJoinCard(role: 'student')"),
    '老师加入班级入口在个人信息设置页，学生入口已从这里移走'],
  [bindingPageSrc.includes("ClassJoinCard(role: 'student')")
    && bindingPageSrc.includes('isStudent'),
    '学生在伴学结伴页按班级号入班'],
  [!studentClassSrc.includes("const _SectionTitle('加入班级')"), '学生班级页不常驻「加入班级」'],
  [studentClassSrc.includes("'去伴学结伴加入'"), '班级空态有去「伴学结伴」入班的跳转'],
  [studentClassSrc.includes('_openClass(controller.classrooms.first.id)'), '学生进班级 tab 自动加载公告与花名册'],
  [teacherPageSrc.includes('const _planPageBg = Color(0xFFF3F5FD)')
    && teacherPageSrc.includes('_PlanStatCard(')
    && teacherPageSrc.includes('_PlanSectionHeader('),
    '教师班级页沿用计划页浅蓝底 / 分组面板 / 彩色卡'],
  [teacherPageSrc.includes("label: '花名册'"), '教师端有班级花名册菜单'],
  [teacherPageSrc.includes('_PlanPageHeader(')
    && (teacherPageSrc.match(/_classSelector\(\)/g)?.length ?? 0) >= 4,
    '作业检查 / 公告 / 花名册与班级页共用大标题与班级面板'],
  [studentClassSrc.includes('_RosterBox('), '学生端能看到班级花名册'],
  [studentClassSrc.includes('_AnnouncementBox('), '班级公告用有色线条方框只列最新'],
  // 断「方框里同时有发布和接收」，不断某一行怎么排版 —— 格式化会把
  // `Text('当日作业'` 拆成多行，按单行文本匹配会误报成「功能丢了」。
  [studentClassSrc.includes("'当日作业'")
    && studentClassSrc.includes("'发布我的作业'")
    && studentClassSrc.includes("'接受'"),
    '当日作业方框含发布与接收两个动作'],
  [teacherPageSrc.includes('WeekStrip('), '作业检查页有周历选日期'],
  [teacherPageSrc.includes('final isHead = controller.progressIsHead.value')
    && teacherPageSrc.includes("subjects: isHead ? _selectedSubjects : const <String>{}")
    // ⚠️ 文件里还有别的 `if (isHead)`，必须钉到「科目面板」那一处，
    // 否则把这里改成 if(true) 仍全绿——2026-12-04 证伪时真踩到。
    && /只有班主任能改科目范围[\s\S]{0,120}if \(isHead\) \.\.\.\[/.test(teacherPageSrc)
    && teacherPageSrc.includes('_SubjectMultiPicker('),
    '科目范围只有班主任可选；任课老师不显示选择框也不做二次过滤'],
  [teacherPageSrc.includes('Wrap(')
    && teacherPageSrc.includes('mainAxisSize: MainAxisSize.min')
    && !teacherPageSrc.includes('ExpansionTile(')
    && !teacherPageSrc.includes('crossAxisCount: 3'),
    '班主任科目面板压成自适应 chip，不再四组展开占大屏'],
  [teacherPageSrc.includes('ClassProgressCompletion.unfinished'), '作业检查页有「有未完成」过滤'],
  // 🔴 2026-12-03：needFix 已交却被 !isFinished 挂红牌写「未完成」，用户明确否决；
  // 李雨霏现场还有「已批改出分数但状态字段停在 pending」的行，也要显示完成待修改。
  [(() => {
    const modelSrc = read(path.join(ROOT, 'frontend/lib/models/classroom_model.dart'));
    return modelSrc.includes('if (!item.isSubmitted && seen.add(item.subject)) item.subject')
      && modelSrc.includes('return group.hasUnfinished;')
      && modelSrc.includes('submittedAt != null && score != null')
      && modelSrc.includes("if (isNeedsUpdate) return '完成待修改';")
      && modelSrc.includes("if (allFinished) return '完成';");
  })(),
    '未完成只认真没交；已批改待修改也算待更新，状态词是「完成待修改」'],
  [teacherPageSrc.includes('pending.isNotEmpty ? _planCardRedBg : _planCardTanBg')
    && teacherPageSrc.includes('group.completionLabel')
    && teacherPageSrc.includes("'完成，共 ${group.items.length} 科'"),
    '完成情况卡片：真没交才红牌，状态由 group.completionLabel 一处出'],
  [rosterTableSrc.includes('sortRosterByStudentNo(')
    && rosterTableSrc.includes('rosterColumns(')
    && rosterTableSrc.includes('final columnCount = constraints.maxWidth >= 330 ? 3 : 2;')
    && rosterTableSrc.includes('rosterCellBackground(member.gender)')
    && rosterTableSrc.includes("'${member.studentNo} ${member.name}'")
    && rosterTableSrc.includes("'— ${member.name}'")
    && rosterTableSrc.includes('height: 30')
    && teacherPageSrc.includes('RosterTable(')
    && studentClassSrc.includes('RosterTable(members: members)')
    && !rosterTableSrc.includes('_rosterBgs')
    && !rosterTableSrc.includes('colorIndex')
    && !rosterTableSrc.includes('Widget _rosterRow('),
    '花名册表格抽成共享 widget：师生两端共用，学号在名前、男生浅绿女生粉色、未填中性灰'],
  [teacherPageSrc.includes("export '../../widgets/roster_table.dart';")
    && !teacherPageSrc.includes('List<ClassroomMemberModel> sortRosterByStudentNo(')
    && !studentClassSrc.includes('CircleAvatar(')
    && !studentClassSrc.includes('for (final member in members)'),
    '花名册排序/分列/底色只在共享文件定义一次，学生端不再逐人头像列表'],
  [(() => {
    const sql = read(path.join(ROOT, 'db/migrations/043_classroom_roster_gender.sql'));
    const route = read(path.join(ROOT, 'backend/data-service/src/routes/classroom.js'));
    const model = read(path.join(ROOT, 'frontend/lib/models/classroom_model.dart'));
    return sql.includes('RETURNS TABLE (id text, name text, student_no text, gender text)')
      && sql.includes("coalesce(u.gender, '')")
      && route.includes('select id, name, student_no, gender from classroom_peer_names($1)')
      && route.includes("gender: x.gender ?? ''")
      && model.includes("gender: textOf(row['gender'])");
  })(),
    '花名册只多放行 gender：受控函数、接口、模型三处对齐，不带手机号'],
  [studentClassSrc.includes('RosterTable(members: members)')
    && rosterTableSrc.includes("'${member.studentNo} ${member.name}'")
    && !rosterTableSrc.includes("'学号 ${member.studentNo}'"),
    '学生花名册与老师同款表格：学号与姓名同行'],
  [!teacherPageSrc.includes('subtitle: Text(member.studentId)'),
    '班级成员列表不把内部 id 显示给人看'],
  [teacherPageSrc.includes("'加入班级需要认证'"),
    '班主任可在班级页设置入班认证'],
  [teacherPageSrc.includes("title: '待确认的学生申请'"),
    '班主任能看到待确认的学生申请'],
  [classJoinCardSrc.includes('是否要班主任确认由该班设置'),
    '学生入班文案不再写死「申请即加入」'],
];
for (const [ok, label] of uiContracts) {
  if (ok) passes.push(label);
  else failures.push(`班级页 UI 契约缺失：${label}`);
}

// ── 12. 家长端「选孩子」与结伴列表（2026-12-03） ─────────────────────────
// 真机：① 首页正文摆着一张「选择孩子」卡，而顶栏本来就有下拉；
//      ② 「已结伴」里出现同一孩子两条，第二条是**另一位家长**的关系行
//         （`student_id = any(可见学生)` 把别人家的关系捞进了家长的列表），
//         且没有账号信息，看不出哪条不对。
// 这两条都不会报错，只会「看起来只是有点怪」，所以用静态契约把修好的形状钉住。
const overviewTabSrc = read(
  path.join(ROOT, 'frontend/lib/pages/parent/tabs/overview_tab.dart'),
);
const childSelectorSrc = read(
  path.join(ROOT, 'frontend/lib/pages/parent/widgets/child_selector.dart'),
);
const relationshipRouteSrc = read(
  path.join(ROOT, 'backend/data-service/src/routes/relationship.js'),
);
const homeContracts = [
  [!overviewTabSrc.includes('ChildSelectorCard'),
    '家长首页正文不再有「选择孩子」方框（顶栏下拉是唯一入口）'],
  [childSelectorSrc.includes('fontSize: 13')
    && childSelectorSrc.includes('isExpanded: true'),
    '顶栏孩子下拉是 13 号粗体小字，且仍 isExpanded（长名字靠省略而不是撑破）'],
  [relationshipRouteSrc.includes('r.parent_id = $1')
    && relationshipRouteSrc.includes('r.student_id = any($1::text[])'),
    '结伴列表按角色限定：家长只看自己发起的，学生只看自己那一行'],
  [relationshipRouteSrc.includes('as student_phone'),
    '结伴列表带账号信息（同名孩子才分得清）'],
];
for (const [ok, label] of homeContracts) {
  if (ok) passes.push(label);
  else failures.push(`家长端契约缺失：${label}`);
}

// ── 13. 公告有效期与测试包升级入口（2026-12-03）─────────────────────────
// ① 公告过期后必须从学生的班级公共区消失，但历史还查得到；
// ② 测试包在个人页的错误入口：`main.dart` 的启动检查只查正式清单，
//    而正式清单比测试包旧 —— 测试卡没挂回来，测试包就再也没有升级入口，
//    且全程不报错（2026-12-03 实际发生过）。
const announceRouteSrc = read(
  path.join(ROOT, 'backend/data-service/src/routes/classroom.js'),
);
const expireContracts = [
  [profilePageSrc.includes('BetaUpdateCard()')
    && profilePageSrc.includes('UpdateChannel.beta'),
    '个人页按构建通道挂「测试版本验证」（测试包的唯一升级入口）'],
  [announceRouteSrc.includes("and (expires_at is null or expires_at > now())"),
    '公告默认列表只回未过期的（NULL = 历史行长期有效）'],
  [announceRouteSrc.includes('includeExpired'),
    '公告支持 includeExpired 查历史'],
  [studentClassSrc.includes('announcementHistory'),
    '学生公告详情里有「历史」一页'],
];
for (const [ok, label] of expireContracts) {
  if (ok) passes.push(label);
  else failures.push(`公告/更新契约缺失：${label}`);
}

// ── 14. APK 签名方案（2026-12-03）──────────────────────────────────────
// 一台手机报「该安装包未包含任何证书」，其他手机能装 —— 包没坏，
// 是 AGP 在 minSdk>=24 时默认只签 v2，而卓易通/部分国产 ROM 的安装器
// 仍只读 v1 的 META-INF/*.RSA。编译与单测对此全绿，只能钉静态契约 + 验产物。
const gradleSigningSrc = read(
  path.join(ROOT, 'frontend/android/app/build.gradle.kts'),
);
const buildApkSrc = read(
  path.join(ROOT, 'scripts/tools/build-local-apk.mjs'),
);
const signingContracts = [
  [gradleSigningSrc.includes('isV1SigningEnabled = true'),
    'release 签名显式打开 v1（AGP 默认关，缺它则卓易通报「未包含任何证书」）'],
  [gradleSigningSrc.includes('getByName("debug")')
    && gradleSigningSrc.includes('isV1SigningEnabled = true'),
    'debug 回退签名同样补 v1（换构建机不能改变「装不装得上」）'],
  [buildApkSrc.includes('v1Entries.length === 0')
    && buildApkSrc.includes('APK Sig Block 42'),
    '打包后自检 v1+v2 都在产物里（缺则构建直接失败，不带病发布）'],
];
for (const [ok, label] of signingContracts) {
  if (ok) passes.push(label);
  else failures.push(`APK 签名契约缺失：${label}`);
}

// ── 15. 一次发布多份作业、一次接受全部（2026-12-03）──────────────────
// 「默认全选」和「点一次全收」都是 UI 行为，编译和单测都可能全绿却整块丢掉
// （比如有人把多选弹窗改回单选）。这里钉住前后端两侧的形状。
const shareRouteSrc = read(
  path.join(ROOT, 'backend/data-service/src/routes/classroom.js'),
);
const shareRepoSrc = read(
  path.join(ROOT, 'frontend/lib/services/http_classroom_repository.dart'),
);
const classroomCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/classroom_controller.dart'),
);
const batchContracts = [
  [shareRouteSrc.includes('homeworkIds')
    && shareRouteSrc.includes('class_homework_share_item'),
    '服务端一次发布收作业 id 数组，逐份落到分享项表'],
  [shareRouteSrc.includes('homeworks: created.map(rowToApi)'),
    '服务端接受时回传全部新作业（不只第一份）'],
  [shareRepoSrc.includes("'homeworkIds': homeworkIds")
    && shareRepoSrc.includes("'homeworkId': homeworkIds.isEmpty"),
    '客户端发批量数组，同时捎上旧字段给没升级的服务端'],
  [studentClassSrc.includes('final selected = <String>{')
    && studentClassSrc.includes('CheckboxListTile'),
    '学生发布弹窗默认全选，且勾选可改'],
  [studentClassSrc.includes('全部接受')
    && studentClassSrc.includes('共 ${item.homeworkItems.length} 项'),
    '收件箱展示项数，多份时按钮是「全部接受」'],
  [studentClassSrc.includes("item.homeworkItems.first.inboxLabel")
    && studentClassSrc.includes("'· ${hw.inboxLabel}'"),
    '收件箱单项标题与多项逐项都走「科目：作业内容」，不许只显示标题'],
  [read(path.join(ROOT, 'frontend/lib/models/classroom_model.dart')).includes("return '$subjectText：$titleText';")
    && read(path.join(ROOT, 'frontend/lib/models/classroom_model.dart')).includes("subject.trim().isEmpty ? '未分科'"),
    '科目/内容显示格式一处定义，空值有兜底'],
  // 🔴 2026-12-03：批里有一份已发过就整批吞掉，HTTP 200 让所有旧判据全绿。
  [shareRouteSrc.includes('const freshIds = ids.filter')
    && shareRouteSrc.includes('skippedCount: ids.length - freshIds.length'),
    '服务端按「作业项」跳过已发过的份，只发布剩余份并如实报数'],
  [studentClassSrc.includes('final publishedIds = <String>{')
    && studentClassSrc.includes('where((x) => !publishedIds.contains(x.id))'),
    '发布弹窗把已发过的项排除在默认全选之外'],
  [shareRepoSrc.includes('ClassPublishResult.fromMap')
    && (() => {
      const body = classroomCtrlSrc.slice(
        classroomCtrlSrc.indexOf('Future<bool> publish({'),
        classroomCtrlSrc.indexOf('Future<List<String>> respond('),
      );
      return body.includes('await loadFor(\'student\')')
        && body.indexOf('await loadFor(\'student\')') < body.indexOf('result.publishedCount');
    })(),
    '发布提示按真实份数写，且写在 loadFor 之后不被清空'],
];
for (const [ok, label] of batchContracts) {
  if (ok) passes.push(label);
  else failures.push(`批量作业契约缺失：${label}`);
}

// ── 16. 数学「随机出题」= 概念打卡「再出一组」同一张设置页 ──────────
// 家长要能在计划页当场自选范围，而不用先去改长期配置。
// 出题参数必须来自设置页返回的 CheckinSetup，不是配置页范围。
const boardWidgetSrc = read(
  path.join(ROOT, 'frontend/lib/widgets/subject_board.dart'),
);
const boardCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/subject_board_controller.dart'),
);
const randomDrillContracts = [
  [boardWidgetSrc.includes('else if (subject == \'数学\')')
    && boardWidgetSrc.includes("Text('随机出题 ›', style: actionStyle)"),
    '计划页数学色块有「随机出题」入口，与英语第二动作同样用 Wrap 防溢出'],
  [boardWidgetSrc.includes("Get.toNamed(\n      '/checkin-setup',\n      arguments: controller.studentId,")
    && boardWidgetSrc.includes('result is CheckinSetup ? result : null'),
    '「随机出题」进概念打卡同一张设置页，并带上当前孩子 id；返回值自己判类型'],
  [boardCtrlSrc.includes('Future<bool> generateFromSetup(CheckinSetup setup)')
    && boardCtrlSrc.includes('knowledgePoints: setup.knowledgePoints')
    && boardCtrlSrc.includes('difficulty: setup.difficulty'),
    '自选范围出题参数全部来自设置页，科目也以 setup 为准'],
];
for (const [ok, label] of randomDrillContracts) {
  if (ok) passes.push(label);
  else failures.push(`随机出题契约缺失：${label}`);
}

// ── 17. 三视角使用帮助（2026-12-04）───────────────────────────────────
const helpSrc = read(path.join(ROOT, 'frontend/lib/pages/shared/help_page.dart'));
const helpContracts = [
  [helpSrc.includes("'teacher' => _kTeacherView")
    && helpSrc.includes("label: '老师视角'"),
    '老师登录默认进老师视角，不再被 role != parent 判成学生'],
  [helpSrc.includes('这份手册给谁 · 什么时候用')
    && helpSrc.includes('这份手册给谁 · 什么场景下用'),
    '学生/家长/老师三份手册都以「使用场景」开头'],
  [helpSrc.includes('今天练什么：配一次，每天点一下')
    && helpSrc.includes('③ 发公告（只有班主任能发）')
    && helpSrc.includes('④ 花名册：名单、学号、性别底色'),
    '家长使用过程与老师四个菜单章节都在'],
  [teacherPageSrc.includes('Icons.help_outline')
    && teacherPageSrc.includes("Get.toNamed('/help')"),
    '老师顶栏有使用帮助入口，老师视角手册能打开'],
];
for (const [ok, label] of helpContracts) {
  if (ok) passes.push(label);
  else failures.push(`使用帮助契约缺失：${label}`);
}

// ── 默认孩子（2026-12-05） ────────────────────────────────────────────
// 多孩家长打开 App 先看谁。三个坑都"不报错，只是看错孩子"：
//   ① 每次都从第一个孩子开始（设定没生效）；
//   ② 顶栏切一下老二就把默认改了（临时查看变成长期设定）；
//   ③ 两个家长账号共用一台手机时默认串号（key 没带 parentId）。
const defaultChildServiceSrc = read(
  path.join(ROOT, 'frontend/lib/services/default_child.dart'),
);
const parentCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/parent_controller.dart'),
);
const authCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/auth_controller.dart'),
);
const bindingTestSrc = read(
  path.join(ROOT, 'frontend/test/class_join_binding_test.dart'),
);
const defaultChildContracts = [
  [defaultChildServiceSrc.includes("static const String prefix = 'parent.defaultStudent.'")
    && defaultChildServiceSrc.includes('keyFor(parentId)'),
    '默认孩子 key 按家长账号隔离（两个账号不串）'],
  [parentCtrlSrc.includes('Future<void> applyDefaultChild(String parentId)')
    && parentCtrlSrc.includes('selectedStudentId.value = valid ?? boundStudents.first.id'),
    '冷启动选中默认孩子；默认无效才回退第一个'],
  [parentCtrlSrc.includes('Future<void> setDefaultStudent(String childId)')
    && parentCtrlSrc.includes('await _writeDefaultChild(parentId, childId);')
    && parentCtrlSrc.includes('selectedStudentId.value = childId;'),
    '设默认写设置并立即切到该孩子（顶栏切换仍不写默认）'],
  [parentCtrlSrc.includes('void resetForAccountSwitch()')
    && parentCtrlSrc.includes("selectedStudentId.value = '';")
    && parentCtrlSrc.includes("defaultStudentId.value = '';")
    && parentCtrlSrc.includes('boundStudents.clear();'),
    '家长端查看/默认状态可清：登出后不再被旧实例带进新账号'],
  [authCtrlSrc.includes('Get.find<ParentController>().resetForAccountSwitch()')
    && bindingPageSrc.includes('parent.selectedStudentId.value = studentId;'),
    '登出清家长查看状态 + 结伴页设默认同步切换，两处接线都在'],
  [bindingPageSrc.includes('_setDefault(myId, item.studentId)')
    && bindingPageSrc.includes('isDefault ? Icons.star_rounded : Icons.star_border_rounded')
    && bindingPageSrc.includes('item.studentId == defaultStudentId.value'),
    '结伴页已结伴卡片带默认星标，点选写入的是该孩子的 studentId'],
  [bindingPageSrc.includes('isParent && active.length > 1')
    && bindingPageSrc.includes('_readDefault = widget.readDefaultChild ?? DefaultChildSettings.load')
    && bindingPageSrc.includes('_writeDefault = widget.writeDefaultChild ?? DefaultChildSettings.save'),
    '星标只对多孩家长显示，读写走本机偏好且可注入'],
  [!profilePageSrc.includes('DefaultChildCard(')
    && !fs.existsSync(path.join(ROOT, 'frontend/lib/widgets/default_child_card.dart')),
    '默认孩子入口唯一：个人页不再重复放卡'],
  [bindingTestSrc.includes("find.byTooltip('设为默认孩子')")
    && bindingTestSrc.includes("find.byIcon(Icons.star_rounded)"),
    '结伴页星标判据存在（防"写了功能没进全量 test"）'],
  [fs.existsSync(path.join(ROOT, 'frontend/test/default_child_test.dart')),
    '默认孩子 controller 判据文件存在'],
];
for (const [ok, label] of defaultChildContracts) {
  if (ok) passes.push(label);
  else failures.push(`默认孩子契约缺失：${label}`);
}

// ── 切孩子时英文阅读缓存刷新 ────────────────────────────────────────────
// CRLF 源码：只用单行 includes，别写 \n。
const readingCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/reading_controller.dart'),
);
const readingSwitchContracts = [
  [readingCtrlSrc.includes('ever<String>(parent.selectedStudentId, (id)')
    && readingCtrlSrc.includes('if (id.isNotEmpty) onStudentSwitched(id);'),
    '阅读控制器监听家长选中的孩子，切换时触发缓存刷新'],
  [readingCtrlSrc.includes('Future<void> onStudentSwitched(String studentId)')
    && readingCtrlSrc.includes('tasks.clear();')
    && readingCtrlSrc.includes('lesson.value = null;')
    && readingCtrlSrc.includes('load(studentId: studentId)'),
    '切孩子先清旧缓存（任务/课文等）再按新 id 重拉'],
  [readingCtrlSrc.includes('if (generation != _tasksGeneration) return;')
    && readingCtrlSrc.includes('if (generation != _todayLogsGeneration) return;'),
    '任务/今日记录有 generation 守卫，旧孩子迟到响应不覆盖新结果'],
  [readingCtrlSrc.includes('_studentSwitch?.dispose();')
    && readingCtrlSrc.includes('Get.isRegistered<ParentController>()'),
    '切换订阅在 onClose 释放，且只挂家长端（学生端不订阅）'],
  [fs.existsSync(path.join(ROOT, 'frontend/test/reading_student_switch_test.dart')),
    '切孩子阅读刷新判据文件存在（防"写了功能没进全量 test"）'],
];
for (const [ok, label] of readingSwitchContracts) {
  if (ok) passes.push(label);
  else failures.push(`切孩子阅读刷新契约缺失：${label}`);
}

// ── 切孩子/切账号的漏网页面（2026-12-06） ────────────────────────────────
// 阅读页那次修完之后顺手排查同类：运行观察默认看错孩子、登出残留、点评草稿
// 串人、打卡进度卡不重拉。四条都是"不报错、只是安静地看错/串号"。
const aiObservePageSrc = read(
  path.join(ROOT, 'frontend/lib/pages/parent/ai_observe_page.dart'),
);
const observeCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/ai_observe_controller.dart'),
);
const checkinEntrySrc = read(
  path.join(ROOT, 'frontend/lib/controllers/checkin_entry_state.dart'),
);
const dailyCommentSrc = read(
  path.join(ROOT, 'frontend/lib/pages/shared/daily_comment_page.dart'),
);
const readAloudCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/read_aloud_controller.dart'),
);
const imaCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/ima_controller.dart'),
);
const leakedSwitchContracts = [
  [aiObservePageSrc.includes('final selected = parent?.selectedStudentId.value')
    && aiObservePageSrc.includes('controller.selectStudent(initial);'),
    '运行观察页默认看当前选中的孩子（不是 bound.first）'],
  [fs.existsSync(path.join(ROOT, 'frontend/test/ai_observe_default_child_test.dart')),
    '运行观察默认孩子判据文件存在'],
  [authCtrlSrc.includes('Get.find<ReadingController>().resetForAccountSwitch()')
    && authCtrlSrc.includes('Get.find<CheckinController>().resetForAccountSwitch()')
    && authCtrlSrc.includes('Get.find<CheckinEntryState>().resetForAccountSwitch()')
    && authCtrlSrc.includes('Get.find<ReadAloudController>().resetForAccountSwitch()')
    && authCtrlSrc.includes('Get.find<ImaController>().resetForAccountSwitch()')
    && authCtrlSrc.includes('Get.find<AiObserveController>().resetForAccountSwitch()'),
    '登出统一清 6 个账号级控制器残留（阅读/打卡/进度卡/朗读/ima/观察）'],
  [readingCtrlSrc.includes('void resetForAccountSwitch()')
    && readingCtrlSrc.includes('_tasksGeneration++;')
    && !readingCtrlSrc.slice(readingCtrlSrc.indexOf('void resetForAccountSwitch()'), readingCtrlSrc.indexOf('void resetForAccountSwitch()') + 1200).includes('imaBooksAvailable.value ='),
    '阅读清残留且保留部署级 ima 开关'],
  [checkinEntrySrc.includes('ever<String>(parent.selectedStudentId, (id)')
    && checkinEntrySrc.includes('load(studentId: id);')
    && checkinEntrySrc.includes('progressByStudent.remove(id);')
    && checkinEntrySrc.includes('void resetForAccountSwitch()'),
    '打卡进度卡切孩子重拉 + 换账号清残留'],
  [dailyCommentSrc.includes('ever<String>(')
    && dailyCommentSrc.includes('_ratingController.text = _defaultRating;')
    && dailyCommentSrc.includes('_contentController.text = _defaultContent;')
    && dailyCommentSrc.includes('_studentWorker?.dispose();'),
    '每日点评切孩子清草稿（含订阅释放）'],
  [fs.existsSync(path.join(ROOT, 'frontend/test/daily_comment_switch_test.dart')),
    '每日点评切孩子判据文件存在'],
  [fs.existsSync(path.join(ROOT, 'frontend/test/checkin_entry_switch_test.dart')),
    '打卡进度卡切孩子判据文件存在'],
  [readAloudCtrlSrc.includes('void resetForAccountSwitch()')
    && readAloudCtrlSrc.includes('_viewStudentId = null;')
    && imaCtrlSrc.includes('void resetForAccountSwitch()')
    && imaCtrlSrc.includes('apiKey.value = \'\';')
    && observeCtrlSrc.includes('void resetForAccountSwitch()')
    && observeCtrlSrc.includes("studentId.value = '';"),
    '朗读/ima/观察三控制器各有清残留方法且清到关键点'],
];

// ── 积分余额的截断陷阱 ──────────────────────────────────────────────
// 流水列表默认只返最近 50 条；余额必须取服务端全表聚合。
// 这个 bug 的表现是「记的分越多，余额反而越少」，完全不报错。
const pointsRouteSrc = read(
  path.join(ROOT, 'backend/data-service/src/routes/points.js'),
);
const bootstrapRouteSrc = read(
  path.join(ROOT, 'backend/data-service/src/routes/bootstrap.js'),
);
const pointCtrlSrc = read(
  path.join(ROOT, 'frontend/lib/controllers/point_controller.dart'),
);
const httpPointSrc = read(
  path.join(ROOT, 'frontend/lib/services/http_point_repository.dart'),
);
const pointModelSrc = read(
  path.join(ROOT, 'frontend/lib/models/point_model.dart'),
);
const dbFacadeSrc = read(
  path.join(ROOT, 'frontend/lib/services/database_service.dart'),
);
const dataApiSrc = read(
  path.join(ROOT, 'frontend/lib/services/data_api_client.dart'),
);
const runTestsSrc = read(
  path.join(ROOT, 'backend/data-service/scripts/run-tests.mjs'),
);
const balanceContracts = [
  [pointsRouteSrc.includes('account: rowToApi(accountRows.rows[0])')
    && pointsRouteSrc.includes('count(*) filter (where ${ALIVE})::int as entry_count'),
    '服务端流水查询返回全表聚合 account（不拿截断 items 求和）'],
  [httpPointSrc.includes('implements PointRepository, PointAccountSource')
    && httpPointSrc.includes("await _api.getJson('/data/points/ledger'")
    && httpPointSrc.includes("final account = data['account'];"),
    '客户端 HTTP 仓储实现权威 account 读取'],
  [pointCtrlSrc.includes('Future<PointAccount> _accountFor(String studentId)')
    && pointCtrlSrc.includes('repo is PointAccountSource')
    && !pointCtrlSrc.includes('account.value = PointAccount.fromLedger(entries);'),
    'PointController 余额取权威 account 而非截断流水'],
  [fs.existsSync(path.join(ROOT, 'backend/data-service/test/points-ledger-account.test.js'))
    && runTestsSrc.includes("'test/points-ledger-account.test.js'"),
    '截断陷阱服务端判据存在且已进测试清单'],
  [fs.existsSync(path.join(ROOT, 'frontend/test/point_balance_authoritative_test.dart')),
    '截断陷阱客户端判据文件存在'],
  [fs.existsSync(path.join(ROOT, 'frontend/test/point_balance_row_fallback_test.dart')),
    '每行 balance 降级判据文件存在'],
  [pointModelSrc.includes('final int? balance;')
    && httpPointSrc.includes('balance: intOrNull(row[\'balance\'])')
    && httpPointSrc.includes('firstWhere((v) => v != null, orElse: () => null)'),
    '客户端接住服务端每行 balance 且降级时优先取它'],
  [dbFacadeSrc.includes('PointRepository,\n        PointAccountSource,')
    && dbFacadeSrc.includes('Future<PointAccount> queryPointAccount(String studentId)')
    && dbFacadeSrc.includes('return (repo as PointAccountSource).queryPointAccount(studentId);'),
    '真机入口 DatabaseService 门面透传权威 account（不只是 HTTP 仓储实现它）'],
  [dataApiSrc.includes('await cache.store(key, Map<String, dynamic>.from(payload));')
    && !dataApiSrc.includes("cache.store(key, <String, dynamic>{'items': items})"),
    '首屏预取整段原样缓存，不把账本 account 丢成只有 items'],
  [bootstrapRouteSrc.includes('function sectionPayload(value)')
    && bootstrapRouteSrc.includes('? { ok: true, ...sectionPayload(r.value) }')
    && !bootstrapRouteSrc.includes('? { ok: true, items: listOf(r.value) }'),
    '服务端预取段保留 handler 的附加字段（pointLedger 的 account 不再被 listOf 丢掉）'],
  [dataApiSrc.includes('Future<Map<String, dynamic>> getJsonFresh(')
    && httpPointSrc.includes("if (data['account'] is! Map && data['items'] is List)")
    && httpPointSrc.includes("_api.getJsonFresh('/data/points/ledger'"),
    '账本缓存缺 account 时强制打真网络拿权威值（存量坏缓存自愈）'],
];
for (const [ok, label] of balanceContracts) {
  if (ok) passes.push(label);
  else failures.push(`积分余额截断契约缺失：${label}`);
}
for (const [ok, label] of leakedSwitchContracts) {
  if (ok) passes.push(label);
  else failures.push(`切孩子/切账号漏网契约缺失：${label}`);
}

// ── 18. 听写功能契约（2026-12-10）────────────────────────────────────────
// 词源是 PDF→MD 的 OCR 表格，错字会教错学生；播报中显示词会让听写失去意义；
// 英语漏 student_id 会串孩子。三条都必须有静态契约盯着，别只靠肉眼。
const dictationRouteSrc = read(path.join(ROOT, 'backend/data-service/src/routes/dictation.js'));
const dictationSqlSrc = read(path.join(ROOT, 'db/migrations/044_dictation.sql'));
const dictationRunnerSrc = read(path.join(ROOT, 'frontend/lib/controllers/dictation_runner.dart'));
const dictationControllerSrc = read(path.join(ROOT, 'frontend/lib/controllers/dictation_controller.dart'));
const dictationPageSrc = read(path.join(ROOT, 'frontend/lib/pages/shared/dictation_page.dart'));
const dictationApiSrc = read(path.join(ROOT, 'frontend/lib/services/dictation_api.dart'));
const dictationModelSrc = read(path.join(ROOT, 'frontend/lib/models/dictation_model.dart'));
const serverTtsSrc = read(path.join(ROOT, 'frontend/lib/services/server_tts.dart'));
const appRouteSrc = read(path.join(ROOT, 'backend/data-service/src/app.js'));
const flutterAppSrc = read(path.join(ROOT, 'frontend/lib/app.dart'));
const studentPlanSrc = read(path.join(ROOT, 'frontend/lib/pages/student/tabs/plan_tab.dart'));
const parentPlanSrc = read(path.join(ROOT, 'frontend/lib/pages/parent/tabs/plans_tab.dart'));
const dictationCardSrc = read(path.join(ROOT, 'frontend/lib/widgets/dictation_card.dart'));
const readAloudCardSrc = read(path.join(ROOT, 'frontend/lib/widgets/read_aloud_card.dart'));
const parentReadAloudCardSrc = read(path.join(ROOT, 'frontend/lib/widgets/parent_read_aloud_card.dart'));
const wordImportSrc = read(path.join(ROOT, 'backend/data-service/src/word_import.js'));
const dictationContracts = [
  // 12-23：公共词表/初一上 新增「短语 | 中文」2 段格式的 MD（284 行）。
  // 写死 3 段 / 见中文就丢 word 段 ⇒ 全行 bad_line、导入被拒、听写选它是空词表，
  // 且全程不报错 —— 本项目反复栽的「静默失败」。
  [wordImportSrc.includes('let meaningAt = -1;')
    && wordImportSrc.includes('HAN.test(parts[i])')
    && wordImportSrc.includes('meaningAt !== parts.length - 1')
    && wordImportSrc.includes('const LATIN = /[a-z]/i;')
    && wordImportSrc.includes('!LATIN.test(word)')
    && !wordImportSrc.includes('parts.length !== 3')
    && !wordImportSrc.includes('if (HAN.test(word)) return;'),
    '词表按内容判列：2 段/3 段都吃，英文段夹中文注解不丢（可证伪：改回写死 3 段则红）'],
  [dictationSqlSrc.includes('CREATE TABLE IF NOT EXISTS dictation_word')
    && dictationSqlSrc.includes("'chinese-g7-shang', 18, '我的白鸽', '邋遢'")
    && dictationSqlSrc.includes("'chinese-g7-shang', 19, '大雁归来', '缄默'")
    && dictationSqlSrc.includes('邈遏→邋遢'),
    '听写词库种子已按课本校对 OCR 错字（邋遢/缄默）'],
  [dictationSqlSrc.includes('GRANT SELECT ON dictation_word TO app_rls')
    && dictationSqlSrc.includes('FORCE ROW LEVEL SECURITY'),
    '听写公共词表 RLS + 只读授权'],
  [dictationRouteSrc.includes('scanSharedWordlists(reader, { grade, term })')
    && dictationRouteSrc.includes('readStudentGradeTerm(client, studentId)')
    && dictationRouteSrc.includes('const hit = scanned.files.find((one) => one.mediaId === mediaId)')
    && dictationRouteSrc.includes('parseWordlist(bytes.toString(\'utf8\')'),
    '英语听写按学生档案年级从公共词表取词，文件必须属于当前年级'],
  [dictationRouteSrc.includes("from > to) throw badRequest('From 不能大于 To')"),
    'From>To 400 而非 403'],
  [dictationRunnerSrc.includes('void pause()')
    && dictationRunnerSrc.includes('if (_phase == DictationPhase.playing) _phase = DictationPhase.paused;'),
    '暂停冻结游标（可证伪：改成空实现则暂停判据红）'],
  [dictationRunnerSrc.includes('List<String> get reportedWords')
    && dictationRunnerSrc.includes('List<String>.unmodifiable(_reported)')
    && !/correct|wrong|score/i.test(dictationRunnerSrc),
    '清单只有词、无对错字段'],
  [dictationPageSrc.includes("Text('第 $done / $total 个词'")
    && !dictationPageSrc.includes('个词：${_c.currentWord}'),
    '播报中不显示当前词（可证伪：显示则 UI 判据红）'],
  [dictationPageSrc.includes("const Key('dictation_word_preview')")
    && dictationPageSrc.includes("Key('dictation_reselect')")
    && dictationPageSrc.includes("Key('dictation_add_word')")
    && dictationPageSrc.includes('List<String> _currentWords()')
    && dictationPageSrc.includes('unawaited(_c.start(words,')
    && !dictationPageSrc.includes('unawaited(_c.start(set.orderedWords,'),
    '语文找到词后先预览，可改可删可加可重选；开始时隐藏词表且按改后清单播报'],
  [dictationPageSrc.includes('_wordRepo.listSharedBooks(_studentId)')
    && dictationApiSrc.includes("'mediaId': mediaId")
    && dictationRouteSrc.includes("await scanSharedWordlists(reader, { grade, term })"),
    '英语从公共词表库按年级取词表，不再要求家长先导入'],
  [dictationRouteSrc.includes('function optionalInt(')
    && dictationRouteSrc.includes('const unitOrder = optionalInt(query?.unitOrder')
    && dictationRouteSrc.includes('const lowest = from ?? entries[0]?.sortNo ?? 0')
    && dictationRouteSrc.includes('const highest = to ?? entries[entries.length - 1]?.sortNo ?? 0')
    && dictationRouteSrc.includes('units,'),
    '英语 Unit/From/To 可缺：不选 From/To = 整个 Unit，并回传单元目录'],
  [dictationPageSrc.includes("Key('dictation_from')")
    && dictationPageSrc.includes("Key('dictation_to')")
    && dictationPageSrc.includes('DropdownButtonFormField<int>')
    && !dictationPageSrc.includes('_numberField('),
    '英语 From/To 是选词下拉，不是填数字（可证伪：改回数字输入则红）'],
  [dictationApiSrc.includes('UnavailableDictationRepository')
    && dictationApiSrc.includes('const UnavailableDictationRepository()'),
    '无云端时空仓储降级、不抛错'],
  [appRouteSrc.includes("'/data/dictation/chinese-words'")
    && appRouteSrc.includes("'/data/dictation/english-words'")
    && flutterAppSrc.includes("name: '/dictation'"),
    '听写端点与前端路由已注册'],
  [studentPlanSrc.includes('const DictationCard()')
    && parentPlanSrc.includes('const DictationCard()'),
    '计划页家长端与学生端都有听写入口'],
  // 12-11 真机：七上词表是 Starter Unit 1–3 + Unit 1–7 共 10 个 `##`，
  // 顺序号 6 是 Starter Unit 3。按顺序号拼「Unit 6」= 选错单元，必须用标题原文。
  [dictationModelSrc.includes('String get displayTitle =>') 
    && dictationPageSrc.includes('u.displayTitle')
    && !dictationPageSrc.includes("Text('Unit ${u.unitOrder}'"),
    '英语单元下拉显示教材标题原文，不按顺序号拼 Unit 编号（可证伪：改回拼编号则红）'],
  // 12-11：中文播报音色。Qwen「Cherry」念单个词被反馈生硬，中文改走
  // 手机直连微软（云希男声）。改回只放行 en 就是听感退化，必须有闸门。
  [serverTtsSrc.includes("language != 'en' && language != 'zh'")
    && serverTtsSrc.includes('TtsVoices.localVoiceFor(lang)'),
    '中文直连微软云希音色（可证伪：改回只放行 en 则红）'],
  // 12-11 真机：改间隔曾「dispose 旧 controller 再新建」，页面 `late final`
  // 字段二次赋值抛 LateInitializationError —— 表现是点开始毫无反应、没声音。
  // 间隔改成可变字段；播报必须与伴读共用 ServerTts（同一套合成/播放）。
  [dictationControllerSrc.includes('ServerTts.speak(word')
    && dictationControllerSrc.includes('int intervalSeconds;')
    && dictationPageSrc.includes('_c.intervalSeconds = _interval')
    && !dictationPageSrc.includes('_c = DictationController('),
    '听写播报与伴读共用 ServerTts；间隔可变不重建（可证伪：改回重建则红）'],
  // 12-11 真机：每个词各自决定「直连还云端」⇒ 一节课忽男忽女（直连一失手就
  // 变 Qwen 女声）；第一个词冷启动连接慢 ⇒ 「点了开始没声」。点开始先把
  // 整份词单备成本地男声，播报期间不再联网。
  // 12-11 晚：词多时全备完要几十秒 ⇒ 并行合成、前 5 个备好就开播，其余后台补；
  // 播到还没备好的词走 `ensureWordPrepared`，绝不直接交给 speak（混音色）。
  [serverTtsSrc.includes('static Future<void> prepareWords(')
    && serverTtsSrc.includes('int concurrency = 3')
    && serverTtsSrc.includes('static Future<void> ensureWordPrepared(')
    && serverTtsSrc.includes('static final Map<String, Future<void>> _inflight')
    && dictationControllerSrc.includes('await ServerTts.ensureWordPrepared(word, language)')
    && dictationControllerSrc.indexOf('await ServerTts.ensureWordPrepared(word, language)')
        < dictationControllerSrc.indexOf('await ServerTts.speak(word, language: language)')
    && dictationPageSrc.includes('static const int _readyBatch = 5')
    && dictationPageSrc.includes('void _checkFirstWords()')
    && dictationPageSrc.includes('await gate.future.timeout(')
    && dictationPageSrc.includes('正在准备语音'),
    '备词并行 + 前 5 个备好就开播，缺词现场补备（可证伪：全备完才开播则红）'],
  // 12-11：「同一个词念两遍」= 读完 → 停 1 秒 → 再读一遍，且**不同词之间的
  // 间隔仍按第一遍的秒数算**。这两条只有源码能钉住：按固定秒数猜会叠音，
  // 把重复读并进间隔则会让间隔越念越长。
  [dictationControllerSrc.includes('int repeatCount;')
    && dictationControllerSrc.includes('ServerTts.waitForSpeechEnd()')
    && dictationControllerSrc.includes('await Future<void>.delayed(repeatGap)')
    && dictationControllerSrc.includes('if (seq != _announceSeq) return;')
    && dictationPageSrc.includes("Key('dictation_repeat_$n')")
    && dictationPageSrc.includes('_c.repeatCount = _repeat')
    && dictationPageSrc.includes("Text('每个词念几遍'"),
    '同词重复读：念完停 1 秒再念，间隔仍按首遍算（可证伪：改回单遍/叠音则红）'],
  // 12-11：「听写完成以后要能对照手写」——自然念完走 finished 出清单，
  // 但真机常用的是「结束听写」按钮。它曾直接调 runner.stop()：状态回 idle、
  // 不同步 controller、定时器也没停 ⇒ 界面退回选范围页，当次词语一个都看不到。
  [dictationRunnerSrc.includes('void finish()')
    && dictationControllerSrc.includes('void finishEarly()')
    && dictationControllerSrc.includes('runner.value.finish()')
    && dictationPageSrc.includes('_c.finishEarly()')
    && dictationPageSrc.includes("Key('dictation_finish_early')")
    && !dictationPageSrc.includes('onPressed: () => _c.runner.value.stop()'),
    '提前结束也进 finished 出本次词语清单（可证伪：按钮改回 runner.stop 则页面判据红）'],
  // 12-11：计划页两块日常入口卡（朗读 / 听写）标题加粗、边框分色。
  // 都套默认灰边时，家长与孩子只能逐字读标题才知道点进去是哪件事。
  [dictationCardSrc.includes('AppColors.dictation')
    && dictationCardSrc.includes('fontWeight: FontWeight.w700')
    && readAloudCardSrc.includes('AppColors.readAloud')
    && readAloudCardSrc.includes('fontWeight: FontWeight.w700')
    && parentReadAloudCardSrc.includes('AppColors.readAloud')
    && !parentReadAloudCardSrc.includes('border: Border.all(color: AppColors.border)'),
    '朗读/听写入口卡标题加粗、边框分色（可证伪：改回灰边或常规字重则红）'],
];
for (const [ok, label] of dictationContracts) {
  if (ok) passes.push(label);
  else failures.push(`听写功能契约缺失：${label}`);
}

// ── 19. 英文阅读积分 + 朗读 1 分钟有效门槛（2026-12-12）──────────────────
// 「读满 5 分钟 = 一次有效阅读」和「录满 1 分钟 = 一次有效朗读」都是
// 写错了不报错、只表现为分不对的规则。判据之外再用静态契约钉住接线：
// 门槛两边一致、积分动作可配置、发分以服务端回值为准、切后台停表。
const readingRouteSrc = read(path.join(ROOT, 'backend/data-service/src/routes/reading.js'));
const readAloudRouteSrc = read(path.join(ROOT, 'backend/data-service/src/routes/read-aloud.js'));
const readingControllerSrc = read(path.join(ROOT, 'frontend/lib/controllers/reading_controller.dart'));
const readingPageSrc = read(path.join(ROOT, 'frontend/lib/pages/student/reading_page.dart'));
const readingModelSrc = read(path.join(ROOT, 'frontend/lib/models/reading_models.dart'));
const readingHttpSrc = read(path.join(ROOT, 'frontend/lib/services/http_reading_repository.dart'));
const readingRepoContractSrc = read(path.join(ROOT, 'frontend/lib/repositories/reading_repository.dart'));
const readingPointSql = read(path.join(ROOT, 'db/migrations/045_reading_points.sql'));
const pointControllerSrc2 = read(path.join(ROOT, 'frontend/lib/controllers/point_controller.dart'));
const pointWidgetsSrc = read(path.join(ROOT, 'frontend/lib/widgets/point_widgets.dart'));

const minSecOf = (src, name) => {
  const m = src.match(new RegExp(`${name}\\s*=\\s*(\\d+)`));
  return m ? Number(m[1]) : -1;
};

const readingPointsContracts = [
  [minSecOf(readingRouteSrc, 'READING_MIN_SECONDS') === 300
    && minSecOf(readingControllerSrc, 'readingMinimumSec') === 300
    && readingRouteSrc.includes('durationSec >= READING_MIN_SECONDS')
    && readingControllerSrc.includes('if (!canMarkRead) return null'),
    '5 分钟门槛前后端一致且两处都守（可证伪：改掉任一处则红）'],
  [pointModelSrc.includes('readingCompleted,')
    && pointModelSrc.includes('return 5;')
    && pointModelSrc.includes('一篇英文读满 5 分钟')
    && pointWidgetsSrc.includes('case PointAction.readingCompleted:')
    && pointControllerSrc2.includes("static String readingKey(String logId) => 'reading:$logId';"),
    '英文阅读完成是可配置动作，有图标与稳定防重键'],
  [readingPageSrc.includes('WidgetsBindingObserver')
    && readingPageSrc.includes('didChangeAppLifecycleState')
    && readingPageSrc.includes('controller.pauseReadingTimer()')
    && readingPageSrc.includes('controller.resumeReadingTimer()')
    && readingPageSrc.includes('final canMark = readingSeconds >= ReadingController.readingMinimumSec')
    && readingPageSrc.includes('onPressed: (busy || !canMark) ? null : onMark'),
    '阅读页倒计时 + 切后台停表 + 未达标按钮不可点（可证伪：去掉 observer 或放开按钮则红）'],
  [readingRouteSrc.includes('duration_sec, points')
    && readingRouteSrc.includes('logId: log?.id')
    && readingPointSql.includes('ADD COLUMN IF NOT EXISTS duration_sec')
    && readingHttpSrc.includes("'durationSec': durationSec")
    && readingRepoContractSrc.includes('int basePoints = 0')
    && readingModelSrc.includes('final int points;')
    && readingModelSrc.includes('json[\'points\']'),
    '打卡写时长/积分、回传 logId，客户端以服务端复算值入账'],
  [readingControllerSrc.includes('await _grantReadingPoints(result, sid')
    && readingControllerSrc.includes('pointsOverride: result.points')
    && readingControllerSrc.includes('idempotencyKey: PointController.readingKey(result.logId)'),
    '发分绑 reading_log 行 id 且用服务端分值（可证伪：换成本地算的分则红）'],
  [pointModelSrc.includes('(seconds: 60, multiplier: 1)')
    && readAloudRouteSrc.includes('{ seconds: 60, multiplier: 1 }')
    && pointModelSrc.includes('满 1 分钟 1 倍'),
    '朗读最低档 1 分钟，前后端阶梯一致（可证伪：改回 180 则红）'],
];
for (const [ok, label] of readingPointsContracts) {
  if (ok) passes.push(label);
  else failures.push(`阅读/朗读积分契约缺失：${label}`);
}

// ── 打卡出题：知识点与错情分行 + knowledge 确定性归一 ───────────────────
const checkinHandlerSrc = read(path.join(ROOT, 'backend/ai-gateway/src/handlers.js'));
const checkinTestSrc = read(path.join(ROOT, 'backend/ai-gateway/test/checkin.test.js'));
const checkinKnowledgeContracts = [
  [checkinHandlerSrc.includes('错情（只用来把握难度，不要写进 knowledge）：')
    && checkinHandlerSrc.includes('transform: (value) => canonicalizeCheckinKnowledge(value, points)')
    && checkinHandlerSrc.includes('const value = transform ? transform(result.value) : result.value;')
    && checkinHandlerSrc.includes('await guard.writeCache(cacheKey, value)'),
    '知识点与错情分行，归一在写缓存前生效（可证伪：错因拼回知识点行或去掉 transform 则红）'],
  [checkinHandlerSrc.includes('function canonicalizeCheckinKnowledge(')
    && checkinHandlerSrc.includes('.sort((a, b) => b.k.length - a.k.length)')
    && checkinHandlerSrc.includes('/^(累计错|错因)/')
    && checkinTestSrc.includes('真正无关的知识点不能靠前缀被误归'),
    '归一只认附加说明且有防误归判据（可证伪：改成无条件前缀匹配则红）'],
];
for (const [ok, label] of checkinKnowledgeContracts) {
  if (ok) passes.push(label);
  else failures.push(`打卡出题 knowledge 归一契约缺失：${label}`);
}

// ── 输出 ────────────────────────────────────────────────────────────────
for (const p of passes) console.log(`  ✅ ${p}`);
for (const w of warnings) console.log(`  ⚠️  ${w}`);
if (failures.length) {
  for (const f of failures) console.error(`  ❌ ${f}`);
  console.error(`\n[verify] 失败：${failures.length} 项`);
  process.exitCode = 1;
} else {
  console.log(`\n[verify] ✅ 全部通过（${passes.length} 项静态检查${warnings.length ? `，${warnings.length} 条已知差异提示` : ''}）`);
  console.log('[verify] 注意：静态自检不替代真库执行、Flutter analyze/test 与端到端探针。');
}
