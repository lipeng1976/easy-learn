// 萌宠目录与图片入库（运维工具，048）—— 把 frontend/assets/images/ 下的
// 38 张 PNG 与 scripts/pet-catalog.json 的目录定义推到服务端：
//   · 图片字节 → imageStore.put（段名 pet_assets）+ pet_asset 一行
//   · 目录元数据 → pet_catalog 一行（version +1）
//
// 之后 APK 不再内嵌这些图片；客户端启动时 GET /data/pet/catalog 拿目录，
// 显示立绘时按资源键 GET /data/pet/asset/file 拉字节并缓存在本机。
// 后台新增萌宠/必杀技 = 往源目录加图 + 改 pet-catalog.json + 跑一次本脚本，
// 无需改 Dart 代码、无需重新发版。
//
// 用法（与 upload-pet-skill-videos.mjs 同形）：
//   npm run upload:pet-assets
//   npm run upload:pet-assets -- --dry-run
//   npm run upload:pet-assets -- --image-root-dir=D:/easy_learn_home/attachments
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import pg from 'pg';

import { createImageStoreFor } from '../src/image-store-factory.js';
import { LOCAL_PG } from '../src/pg-local.js';
import { PET_ASSET_SEGMENT } from '../src/routes/pet.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(here, '..', '..', '..');
const DEFAULT_IMAGES = 'D:/easy_learn_home/tmp/pet_assets_staging';
const CATALOG_JSON = path.join(here, 'pet-catalog.json');

const args = process.argv.slice(2);
const has = (flag) => args.includes(flag);
const valueOf = (flag) => {
  const hit = args.find((a) => a.startsWith(`${flag}=`));
  return hit === undefined ? null : hit.slice(flag.length + 1);
};

const dryRun = has('--dry-run');
const imagesDir = valueOf('--assets-dir') ?? DEFAULT_IMAGES;
const imageRootDir = valueOf('--image-root-dir') ?? process.env.IMAGE_ROOT_DIR ?? '';
const storeEnv = { ...process.env, IMAGE_ROOT_DIR: imageRootDir };

const databaseUrl = valueOf('--database-url');
const pgHost = valueOf('--pg-host');
const pgPortRaw = valueOf('--pg-port');
const pgUser = valueOf('--pg-user');
const pgDatabase = valueOf('--pg-database');

function dbConfig() {
  if (databaseUrl !== null) {
    return {
      label: databaseUrl.replace(/:\/\/([^:/@]+):[^@]*@/, '://$1:***@'),
      config: { connectionString: databaseUrl },
    };
  }
  if (pgHost !== null || pgPortRaw !== null || pgUser !== null) {
    const user = pgUser ?? LOCAL_PG.admin.user;
    return {
      label: `${pgHost ?? '127.0.0.1'}:${pgPortRaw ?? LOCAL_PG.port}/${pgDatabase ?? LOCAL_PG.database} as ${user}`,
      config: {
        host: pgHost ?? '127.0.0.1',
        port: Number(pgPortRaw ?? LOCAL_PG.port),
        user,
        password: user === LOCAL_PG.admin.user
          ? LOCAL_PG.admin.password
          : (user === LOCAL_PG.app.user ? LOCAL_PG.app.password : ''),
        database: pgDatabase ?? LOCAL_PG.database,
      },
    };
  }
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

/** 递归收集 PNG，资源键 = 相对 imagesDir 的 POSIX 路径（如 `猫玲薇/猫玲薇.png`）。 */
async function collectImages(root) {
  const out = [];
  async function walk(dir, prefix) {
    for (const node of await fs.readdir(dir, { withFileTypes: true })) {
      const abs = path.join(dir, node.name);
      const key = prefix ? `${prefix}/${node.name}` : node.name;
      if (node.isDirectory()) await walk(abs, key);
      else if (node.isFile() && node.name.toLowerCase().endsWith('.png')) {
        out.push({ key, abs });
      }
    }
  }
  await walk(root, '');
  return out.sort((a, b) => a.key.localeCompare(b.key));
}

/** 目录 JSON 里引用的所有资源键 —— 缺一个就报错，不让目录指向空图。 */
function referencedKeys(catalog) {
  const keys = new Set();
  for (const p of catalog.pets ?? []) {
    if (p.portraitAsset) keys.add(p.portraitAsset);
    for (const a of p.extraPortraits ?? []) keys.add(a);
    for (const e of p.expressionAssets ?? []) {
      if (e?.asset) keys.add(e.asset);
    }
  }
  for (const o of catalog.outfits ?? []) {
    if (o.asset) keys.add(o.asset);
  }
  return keys;
}

const db = dbConfig();
const store = createImageStoreFor(storeEnv);
const catalog = JSON.parse(await fs.readFile(CATALOG_JSON, 'utf8'));
const images = await collectImages(imagesDir);
const present = new Set(images.map((one) => one.key));
const missing = [...referencedKeys(catalog)].filter((k) => !present.has(k));

console.log('═══════════════════════════════════════════════════════');
console.log('  萌宠目录与图片入库（048）');
console.log(`  库    ${db.label}`);
console.log(`  存储  IMAGE_DRIVER=${storeEnv.IMAGE_DRIVER ?? 'fs(默认)'} 根=${store.root || '(未配置)'}`);
console.log(`  图片  ${images.length} 张  ← ${imagesDir}`);
console.log(`  目录  pets=${(catalog.pets ?? []).length} skills=${(catalog.skills ?? []).length} outfits=${(catalog.outfits ?? []).length} rules=${JSON.stringify(catalog.rules ?? {})}`);
console.log('═══════════════════════════════════════════════════════');

if (missing.length > 0) {
  console.error('目录引用了不存在的图片资源键：');
  for (const k of missing) console.error('  ' + k);
  process.exit(1);
}
if (store.ready === false) {
  console.error('存储根目录为空 —— 显式指定 --image-root-dir 或设 IMAGE_ROOT_DIR');
  process.exit(1);
}
if (dryRun) {
  console.log(`--dry-run：将上传 ${images.length} 张图片并 upsert pet_catalog`);
  process.exit(0);
}

const client = new pg.Client(db.config);
try {
  await client.connect();
  const tables = await client.query(
    `select to_regclass('public.pet_catalog') as c, to_regclass('public.pet_asset') as a`,
  );
  if (tables.rows[0].c == null || tables.rows[0].a == null) {
    console.error('库里缺 pet_catalog / pet_asset 表 —— 先跑迁移：npm run migrate');
    process.exit(1);
  }

  for (const one of images) {
    const bytes = await fs.readFile(one.abs);
    const saved = await store.put({
      studentId: PET_ASSET_SEGMENT,
      bytes,
      mimeType: 'image/png',
    });
    await client.query(
      `insert into pet_asset (asset_key, storage_key, mime_type, byte_size, updated_at)
       values ($1, $2, $3, $4, now())
       on conflict (asset_key) do update set
         storage_key = excluded.storage_key,
         mime_type = excluded.mime_type,
         byte_size = excluded.byte_size,
         updated_at = now()`,
      [one.key, saved.storageKey, saved.mimeType, saved.byteSize],
    );
  }
  console.log(`已上传 ${images.length} 张图片`);

  const prev = await client.query(`select version from pet_catalog where id = 1`);
  const version = Number(prev.rows[0]?.version ?? 0) + 1;
  const rules = catalog.rules ?? { adoptPoints: 100, skillFish: 100 };
  await client.query(
    `insert into pet_catalog (id, version, pets_json, skills_json, outfits_json, rules_json, updated_at)
     values (1, $1, $2::jsonb, $3::jsonb, $4::jsonb, $5::jsonb, now())
     on conflict (id) do update set
       version = excluded.version,
       pets_json = excluded.pets_json,
       skills_json = excluded.skills_json,
       outfits_json = excluded.outfits_json,
       rules_json = excluded.rules_json,
       updated_at = now()`,
    [
      version,
      JSON.stringify(catalog.pets ?? []),
      JSON.stringify(catalog.skills ?? []),
      JSON.stringify(catalog.outfits ?? []),
      JSON.stringify(rules),
    ],
  );

  const check = await client.query(`select version from pet_catalog where id = 1`);
  const assets = await client.query(`select count(*)::int as n from pet_asset`);
  console.log(`目录已入库：version=${check.rows[0].version}，pet_asset 行数=${assets.rows[0].n}`);
} finally {
  await client.end().catch(() => {});
}
