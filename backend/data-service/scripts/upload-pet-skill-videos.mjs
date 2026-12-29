// 技能视频入库（运维工具）—— 把 D:/easy_learn_home/pet/<萌宠名>/skill/*.mp4
// 落到服务端存储，并往 `pet_skill_video` 写一行元数据。
//
// ── 为什么需要它（而不是走 HTTP PUT）────────────────────────────────
// 客户端 `DataApiClient.uploadBytes` 用的是 **POST**，而服务端上传路由是
// `PUT /data/pet/skill-video`（raw 字节，见 `src/app.js:333`）—— 客户端侧
// **没有对应方法**。用 Python 走 HTTP 又得先模拟一次登录换 token。
// 所以这条运维路径直连：直连 PG 写元数据 + 直接用 `imageStore.put` 落字节。
//
// ⚠️ 它必须与 `uploadPetSkillVideo`（`src/routes/pet.js:294`）**同形**：
// 键由 `store.put` 生成、MIME 由 `validateUpload` 归一、upsert SQL 逐字一致。
// 任何一处走样，客户端就会在「上传成功」之后取不到视频。
//
// ── 用法 ─────────────────────────────────────────────────────────────
//   npm run upload:pet-videos                        # 演示栈的库（55433），9 条全传
//   npm run upload:pet-videos -- --dry-run           # 只打印，不写盘不写库
//   npm run upload:pet-videos -- --only=4,9          # 只传指定技能
//   npm run upload:pet-videos -- --port=55433 --image-root-dir=D:/easylearn/image
//
// 库连接优先级：`--database-url` > `PG*` 环境变量 > `LOCAL_PG`（演示栈端口 + admin）。
// 实际连的是哪个 host/port/库/角色**一定会打印** —— 连错库是这条路上最安静的失败。
//
// ── 它不动的东西 ─────────────────────────────────────────────────────
// `frontend/assets/skills/` 与 `import_pet_assets.py` 的视频拷贝段：
// 视频不再打进 APK（见 `db/migrations/047_pet_skill_video.sql` 文件头），
// 但源目录 `D:/easy_learn_home/pet/` 里的中文 mp4 是**唯一素材真值**，
// 本脚本每次都是重新读源、重新上传 —— 不做增量、不记「上次传到哪」。
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import pg from 'pg';

import { createImageStoreFor } from '../src/image-store-factory.js';
import { LOCAL_PG } from '../src/pg-local.js';
import { SKILL_VIDEOS, SKILL_VIDEO_SEGMENT } from '../src/routes/pet.js';

const here = path.dirname(fileURLToPath(import.meta.url));
/** 素材源目录（与 `scripts/tools/import_pet_assets.py` 的 SRC 一致）。 */
const PET_SOURCE_DIR = 'D:/easy_learn_home/pet';
/**
 * `petId` → 源目录名。**源目录用的是中文宠物名，不是 petId**。
 *
 * `SKILL_VIDEOS` 里的 `petId` 是客户端的标识（`cat`/`xiaojiu`/`mengxiaoniu`），
 * 而素材按中文目录名存放（见 `import_pet_assets.py` 的 `VIDEO_MAP` 键）。
 * 这里补上这一层映射 —— 拿 petId 直接拼路径的表现是
 * 「9 条全部 SKIP：源文件不存在」，而不是「映射写错了」。
 */
const PET_SOURCE_DIR_NAME = {
  cat: '猫玲薇',
  xiaojiu: '猫小九',
  mengxiaoniu: '萌小妞',
  danxiaofen: '蛋小粉',
};
/** 仓库根 —— 用于定位 `scripts/tools/import_pet_assets.py`。 */
const REPO_ROOT = path.resolve(here, '..', '..', '..');
const VIDEO_MAP_PY = path.join(REPO_ROOT, 'scripts', 'tools', 'import_pet_assets.py');

// ── 参数 ──────────────────────────────────────────────────────────────

const args = process.argv.slice(2);
const has = (flag) => args.includes(flag);
const valueOf = (flag) => {
  const hit = args.find((a) => a.startsWith(`${flag}=`));
  return hit === undefined ? null : hit.slice(flag.length + 1);
};

const dryRun = has('--dry-run');
const onlyArg = valueOf('--only');
const only = onlyArg === null
  ? null
  : onlyArg
    .split(',')
    .map((s) => Number(s.trim()))
    .filter((n) => Number.isInteger(n) && n > 0);

if (only !== null && only.length === 0) {
  console.error(`--only 没解析出任何技能 id（收到的是「${onlyArg}」）`);
  process.exit(1);
}

/** 存储根目录：`--image-root-dir` 覆盖环境（与 dev-stack.mjs 的默认值同形）。 */
const imageRootDir = valueOf('--image-root-dir') ?? process.env.IMAGE_ROOT_DIR ?? '';
const storeEnv = { ...process.env, IMAGE_ROOT_DIR: imageRootDir };

// ── 库连接 ────────────────────────────────────────────────────────────

const databaseUrl = valueOf('--database-url');
const pgHost = valueOf('--pg-host');
const pgPortRaw = valueOf('--pg-port');
const pgUser = valueOf('--pg-user');
const pgDatabase = valueOf('--pg-database');

function dbConfig() {
  if (databaseUrl !== null) {
    // 口令不能进日志：label 会把连接串原样打印出来。
    return {
      label: databaseUrl.replace(/:\/\/([^:/@]+):[^@]*@/, '://$1:***@'),
      config: { connectionString: databaseUrl },
    };
  }
  if (pgHost !== null || pgPortRaw !== null || pgUser !== null) {
    return {
      label: `${pgHost ?? '127.0.0.1'}:${pgPortRaw ?? LOCAL_PG.port}/${pgDatabase ?? LOCAL_PG.database} as ${pgUser ?? LOCAL_PG.admin.user}`,
      config: {
        host: pgHost ?? '127.0.0.1',
        port: Number(pgPortRaw ?? LOCAL_PG.port),
        user: pgUser ?? LOCAL_PG.admin.user,
        // 口令仍由 shared/dev-credentials.js 供（显式给了角色才换口令来源）
        password: (pgUser ?? LOCAL_PG.admin.user) === LOCAL_PG.admin.user
          ? LOCAL_PG.admin.password
          : (pgUser === LOCAL_PG.app.user ? LOCAL_PG.app.password : ''),
        database: pgDatabase ?? LOCAL_PG.database,
      },
    };
  }
  // PG* 环境变量（与 scripts/migrate.mjs 同口径）：运维连接优先，
  // 没有才回落应用连接。写 pet_skill_video 需要运维/管理员身份。
  const envUser = process.env.PG_OPS_USER ?? process.env.PGUSER;
  if (process.env.PGHOST || process.env.PGPORT || process.env.PGDATABASE || envUser) {
    const user = envUser ?? LOCAL_PG.admin.user;
    const host = process.env.PGHOST ?? '127.0.0.1';
    const port = Number(process.env.PGPORT ?? LOCAL_PG.port);
    const database = process.env.PGDATABASE ?? LOCAL_PG.database;
    return {
      label: `${host}:${port}/${database} as ${user}`,
      config: {
        host,
        port,
        user,
        password: process.env.PG_OPS_USER
          ? (process.env.PG_OPS_PASSWORD ?? '')
          : (process.env.PGPASSWORD ?? ''),
        database,
      },
    };
  }
  return {
    label: `${LOCAL_PG.database} @ 127.0.0.1:${LOCAL_PG.port} as ${LOCAL_PG.admin.user}`,
    config: {
      host: '127.0.0.1',
      port: LOCAL_PG.port,
      user: LOCAL_PG.admin.user,
      password: LOCAL_PG.admin.password,
      database: LOCAL_PG.database,
    },
  };
}

// ── 源文件名：从 import_pet_assets.py 的 VIDEO_MAP 反查 ───────────────
//
// 只有一处映射真值（那张 Python 表），所以这里**解析它**而不是再抄一份。
// 抄一份的代价是「改了 Python 表、Node 这边悄悄还是旧名」——
// 表现是 `文件不存在`，而不是「映射不一致」。
//
// ⚠️ 正则取的是 `VIDEO_MAP = { ... }` 里所有 `"中文.mp4": "skill_xxx.mp4"` 对，
// 与 `pet_defs.dart` 无关；解析不出来就退出，**不静默退化成空映射**。
async function readVideoMap() {
  const text = await fs.readFile(VIDEO_MAP_PY, 'utf8');
  const block = text.match(/VIDEO_MAP\s*=\s*\{[\s\S]*?\n\}/);
  if (block === null) {
    console.error(`在 ${VIDEO_MAP_PY} 里找不到 VIDEO_MAP 表 —— 源文件名映射没地方读了`);
    process.exit(1);
  }
  const compact = block[0].replace(/\s+/g, '');
  const pairs = [...compact.matchAll(/"([^"]+\.mp4)":"(skill_[a-z_]+\.mp4)"/g)]
    .map((m) => ({ sourceName: m[1], fileName: m[2] }));
  const byFile = new Map(pairs.map((p) => [p.fileName, p.sourceName]));
  return byFile;
}

// ── 主流程 ────────────────────────────────────────────────────────────

const targets = SKILL_VIDEOS.filter((one) => only === null || only.includes(one.skillId));

if (targets.length === 0) {
  console.error('没有要传的技能 —— --only 里的 id 都不在 SKILL_VIDEOS 清单里');
  console.error(`清单：${SKILL_VIDEOS.map((one) => one.skillId).join(', ')}`);
  process.exit(1);
}

const db = dbConfig();
const store = createImageStoreFor(storeEnv);

console.log('═══════════════════════════════════════════════════════');
console.log('  技能视频入库');
console.log(`  库    ${db.label}`);
console.log(`  存储  IMAGE_DRIVER=${storeEnv.IMAGE_DRIVER ?? 'fs(默认)'} 根=${store.root || '(未配置)'}`);
console.log(`  目标  ${targets.length} 条${dryRun ? '（--dry-run，不写任何东西）' : ''}`);
console.log('═══════════════════════════════════════════════════════');

if (store.ready === false) {
  console.error('');
  console.error('存储根目录是空的 —— 字节没地方落。');
  console.error('  本机部署的默认值是 D:/easylearn/image（见 scripts/dev-stack.mjs:152）');
  console.error('  显式指定：npm run upload:pet-videos -- --image-root-dir=D:/easylearn/image');
  console.error('  或设环境变量 IMAGE_ROOT_DIR');
  process.exit(1);
}

let client = null;
try {
  const byFile = await readVideoMap();

  /** 逐条解析源文件路径。返回 null 表示这条没有可用源（跳过，不报错）。 */
  const resolveSource = async (one) => {
    const sourceName = byFile.get(one.fileName);
    if (sourceName === undefined) {
      console.log(`  SKIP 技能 ${one.skillId}：VIDEO_MAP 里没有 ${one.fileName} 的源中文名`);
      return null;
    }
    const petDir = PET_SOURCE_DIR_NAME[one.petId];
    if (petDir === undefined) {
      console.log(`  SKIP 技能 ${one.skillId}：petId=${one.petId} 不在源目录映射里`);
      return null;
    }
    const abs = path.join(PET_SOURCE_DIR, petDir, 'skill', sourceName);
    try {
      const st = await fs.stat(abs);
      if (!st.isFile()) {
        console.log(`  SKIP 技能 ${one.skillId}：${abs} 不是文件`);
        return null;
      }
      return { abs, sourceName, size: st.size };
    } catch {
      console.log(`  SKIP 技能 ${one.skillId}：源文件不存在 ${abs}`);
      return null;
    }
  };

  // ── 一、先把 9 条源文件全部核对一遍 ───────────────────────────────
  console.log('');
  console.log('【一、源文件核对】');
  const prepared = [];
  for (const one of targets) {
    const src = await resolveSource(one);
    if (src === null) continue;
    prepared.push({ ...one, ...src });
    console.log(`  ok    技能 ${String(one.skillId).padStart(2)} ${one.petId}`
      + ` ${one.fileName} ← ${src.sourceName}（${(src.size / 1024 / 1024).toFixed(2)} MB）`);
  }

  if (prepared.length === 0) {
    console.error('');
    console.error(`一条源文件都没找到。检查 ${PET_SOURCE_DIR} 在不在、里面有没有 <萌宠名>/skill/。`);
    process.exit(1);
  }

  if (dryRun) {
    console.log('');
    console.log('【二、--dry-run 到此为止】');
    console.log(`  将写入 ${prepared.length} 个对象 + upsert ${prepared.length} 行`);
    console.log('  去掉 --dry-run 才会真写。');
    process.exit(0);
  }

  // ── 二、连库 ───────────────────────────────────────────────────────
  client = new pg.Client(db.config);
  try {
    await client.connect();
  } catch (e) {
    console.error(`连不上 ${db.label}：${e?.message ?? e}`);
    console.error('');
    console.error('这个库由 dev-stack 持有（演示栈），先把它开着：');
    console.error('  cd backend/data-service && npm run dev:stack');
    process.exit(1);
  }

  const table = await client.query(`select to_regclass('public.pet_skill_video') as t`);
  if (table.rows[0].t == null) {
    console.error('');
    console.error('库里没有 pet_skill_video 表 —— 先跑迁移：');
    console.error('  cd backend/data-service && npm run migrate');
    process.exit(1);
  }

  // ── 三、逐条 put + upsert ──────────────────────────────────────────
  //
  // ⚠️ 顺序是「先落字节、后写库」。反过来（先写库）会出现
  // 「库里有行、字节不在」—— 那正是 `signPetSkillVideo` 的
  // `not_on_server` 分支要挡的形状，而它挡不住**上传中途**产生的那种。
  console.log('');
  console.log('【二、落字节 + 写库】');
  const done = [];
  for (const one of prepared) {
    const bytes = await fs.readFile(one.abs);
    const saved = await store.put({
      studentId: SKILL_VIDEO_SEGMENT,
      bytes,
      mimeType: 'video/mp4',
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
      [one.skillId, saved.storageKey, saved.mimeType, one.fileName, saved.byteSize],
    );

    done.push({ skillId: one.skillId, fileName: one.fileName, storageKey: saved.storageKey, byteSize: saved.byteSize });
    console.log(`  put   技能 ${String(one.skillId).padStart(2)} ${saved.storageKey}`
      + `（${(saved.byteSize / 1024 / 1024).toFixed(2)} MB）`);
  }

  // ── 三、回读核对 ───────────────────────────────────────────────────
  //
  // 写库成功不等于**读得回来**。回读是这条运维路径唯一的反向判据 ——
  // 少了它，「上传成功」四个字只能证明 SQL 没抛异常。
  console.log('');
  console.log('【三、回读核对】');
  const readback = await client.query(
    `select skill_id, storage_key, file_name, byte_size from pet_skill_video
     where skill_id = any($1::int[]) order by skill_id`,
    [done.map((one) => one.skillId)],
  );
  for (const row of readback.rows) {
    const expect = done.find((one) => one.skillId === Number(row.skill_id));
    const keyOk = expect !== undefined && expect.storageKey === row.storage_key;
    const sizeOk = expect !== undefined && expect.byteSize === Number(row.byte_size);
    const bytesOk = await store.get(row.storage_key).then((b) => b.length === Number(row.byte_size)).catch(() => false);
    console.log(`  ${keyOk && sizeOk && bytesOk ? 'ok  ' : 'BAD '}技能 ${String(row.skill_id).padStart(2)}`
      + ` ${row.file_name} 库=${row.storage_key} 字节=${Number(row.byte_size)}`
      + ` 键一致=${keyOk ? 'y' : 'n'} 大小一致=${sizeOk ? 'y' : 'n'} 字节可读=${bytesOk ? 'y' : 'n'}`);
  }

  console.log('');
  console.log(`完成：${done.length} 条已入库，库里的总行数见上。`);
  console.log('客户端侧无需改动 —— 它按 skillId 拉 `/data/pet/skill-video/file`，');
  console.log('本机有缓存就用缓存，没有就再拉一次（lib/pet/services/pet_skill_video_loader.dart）。');
} finally {
  if (client !== null) await client.end().catch(() => {});
}
