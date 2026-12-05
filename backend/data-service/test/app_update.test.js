import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { buildRoutes, createApp } from '../src/app.js';
import { createUpdateRoutes } from '../src/routes/app_update.js';

/**
 * 本机版 App 更新的服务端判据（正式 / 测试双通道）。
 *
 * 这个端点**刻意不碰数据库**（登录前也要能检查更新），所以测试用假连接池即可：
 * 真跑的是「读 manifest → 回契约 → 回字节」这条链，而不是在测 PG。
 *
 * 最要紧的一条：**只有测试清单时，正式端点必须回 available:false**。
 * 它一旦回落去读测试清单，开发过程中的每次打包都会让所有客户端弹升级，
 * 而界面上完全正常 —— 典型的静默失败。
 */

const dirs = [];
after(() => dirs.forEach((d) => rmSync(d, { recursive: true, force: true })));

const MANIFEST_OF = { stable: 'manifest.json', beta: 'manifest-beta.json' };

function tempDir() {
  const d = mkdtempSync(join(tmpdir(), 'easylearn-update-'));
  dirs.push(d);
  return d;
}

function seed(dir, {
  apkBytes = Buffer.from('APK-BYTES-FOR-TEST'),
  fileName = 'easy-learn-local-test.apk',
  override = {},
  channel = 'stable',
} = {}) {
  writeFileSync(join(dir, fileName), apkBytes);
  const manifest = {
    versionCode: 20261123,
    versionName: '1.0.1 (20261123)',
    changelog: '修复更新检测',
    fileName,
    size: apkBytes.length,
    sha256: createHash('sha256').update(apkBytes).digest('hex'),
    publishedAt: '2026-11-23T09:15:00+08:00',
    channel,
    // 故意多塞一个内部字段：客户端契约不该把它原样回出去。
    internalBuildPath: 'D:/secret/path',
    ...override,
  };
  writeFileSync(join(dir, MANIFEST_OF[channel]), JSON.stringify(manifest));
  return { apkBytes, fileName };
}

test('未配置目录 / 目录为空 → 两条通道都 available:false，不抛错（静默降级）', async () => {
  for (const dir of ['', tempDir()]) {
    const routes = createUpdateRoutes({ updatePackageDir: dir });
    assert.deepEqual(await routes.checkUpdate(), { available: false, latest: null });
    assert.deepEqual(await routes.checkBetaUpdate(), { available: false, latest: null });
  }
});

test('清单回契约字段，且不泄露内部字段与绝对路径', async () => {
  const dir = tempDir();
  const { apkBytes } = seed(dir);
  const routes = createUpdateRoutes({ updatePackageDir: dir });
  const result = await routes.checkUpdate();

  assert.equal(result.available, true);
  assert.equal(result.latest.versionCode, 20261123);
  assert.equal(result.latest.versionName, '1.0.1 (20261123)');
  assert.equal(result.latest.sha256.length, 64);
  assert.deepEqual(Object.keys(result.latest).sort(), [
    'changelog', 'fileName', 'publishedAt', 'sha256', 'size', 'versionCode', 'versionName',
  ]);
  assert.ok(!JSON.stringify(result).includes('internalBuildPath'));
  assert.ok(!JSON.stringify(result).includes('channel'));
  assert.ok(!JSON.stringify(result).includes(dir));
  assert.equal(result.latest.size, apkBytes.length);
});

test('清单不完整（sha256 非法 / versionCode=0）→ 两条通道都 available:false，不让客户端反复弹', async () => {
  for (const channel of ['stable', 'beta']) {
    const dir = tempDir();
    const routes = createUpdateRoutes({ updatePackageDir: dir });
    for (const override of [{ sha256: 'abc' }, { versionCode: 0 }, { fileName: '' }]) {
      seed(dir, { override, channel });
      assert.deepEqual(await routes.checkUpdate(), { available: false, latest: null }, `正式 ${channel} ${JSON.stringify(override)}`);
      assert.deepEqual(await routes.checkBetaUpdate(), { available: false, latest: null }, `测试 ${channel} ${JSON.stringify(override)}`);
    }
  }
});

test('下载回原始字节 + APK content-type + content-length', async () => {
  const dir = tempDir();
  const { apkBytes } = seed(dir);
  const routes = createUpdateRoutes({ updatePackageDir: dir });

  const res = await routes.downloadApk();
  assert.equal(res.status, 200);
  assert.equal(res.headers['content-type'], 'application/vnd.android.package-archive');
  assert.equal(res.headers['content-length'], String(apkBytes.length));
  assert.deepEqual(res.body, apkBytes);
});

test('路径穿越被挡：两条通道的 fileName 带 ../ 时都 404，不读文件', async () => {
  for (const channel of ['stable', 'beta']) {
    const dir = tempDir();
    seed(dir, { override: { fileName: '../outside.apk' }, channel });
    const routes = createUpdateRoutes({ updatePackageDir: dir });
    const download = channel === 'beta' ? routes.downloadBetaApk : routes.downloadApk;
    await assert.rejects(() => download(), (e) => e.code === 'not_found' && e.status === 404);
  }
});

// ── 双通道：下面三条是这次功能的核心判据 ──────────────────────────────────

test('★ 只有测试清单时，正式端点必须回 available:false（测试包不提示自动升级）', async () => {
  const dir = tempDir();
  seed(dir, { channel: 'beta', fileName: 'beta-only.apk' });
  const routes = createUpdateRoutes({ updatePackageDir: dir });

  assert.deepEqual(await routes.checkUpdate(), { available: false, latest: null });
  await assert.rejects(() => routes.downloadApk(), (e) => e.code === 'not_found' && e.status === 404);
  const beta = await routes.checkBetaUpdate();
  assert.equal(beta.available, true);
  assert.equal(beta.latest.fileName, 'beta-only.apk');
});

test('★ 只有正式清单时，测试端点回 available:false，不回落到正式包', async () => {
  const dir = tempDir();
  seed(dir, { fileName: 'stable-only.apk' });
  const routes = createUpdateRoutes({ updatePackageDir: dir });

  assert.deepEqual(await routes.checkBetaUpdate(), { available: false, latest: null });
  await assert.rejects(() => routes.downloadBetaApk(), (e) => e.code === 'not_found' && e.status === 404);
  assert.equal((await routes.checkUpdate()).latest.fileName, 'stable-only.apk');
});

test('★ 两份清单共存：各自回自己的版本，各自下载自己的字节（通道隔离）', async () => {
  const dir = tempDir();
  const stableBytes = Buffer.from('STABLE-APK-BYTES');
  const betaBytes = Buffer.from('BETA-APK-BYTES-AND-LONGER');
  seed(dir, {
    channel: 'stable',
    fileName: 'stable.apk',
    apkBytes: stableBytes,
    override: { versionCode: 100, versionName: '1.0.0 正式' },
  });
  seed(dir, {
    channel: 'beta',
    fileName: 'beta.apk',
    apkBytes: betaBytes,
    override: { versionCode: 200, versionName: '1.0.1 测试' },
  });
  const routes = createUpdateRoutes({ updatePackageDir: dir });

  const stable = await routes.checkUpdate();
  const beta = await routes.checkBetaUpdate();
  assert.equal(stable.latest.versionCode, 100);
  assert.equal(stable.latest.fileName, 'stable.apk');
  assert.equal(beta.latest.versionCode, 200);
  assert.equal(beta.latest.fileName, 'beta.apk');
  // 「版本更高」本身不能成为混通道的理由：测试包比正式包新是常态。
  assert.ok(beta.latest.versionCode > stable.latest.versionCode);

  assert.deepEqual((await routes.downloadApk()).body, stableBytes);
  assert.deepEqual((await routes.downloadBetaApk()).body, betaBytes);
});

test('通过 createApp 走公开路由：四条端点、清单包信封、下载是 raw 字节', async () => {
  const dir = tempDir();
  const { apkBytes } = seed(dir);
  seed(dir, { channel: 'beta', fileName: 'beta.apk', apkBytes: Buffer.from('BETA-BYTES') });
  // 公开分支会借一次鉴权连接开事务，但这个端点不查库 —— 假连接足够。
  const fakeAuthPool = {
    connect: async () => ({ query: async () => ({ rows: [] }), release() {} }),
  };
  const app = createApp({
    pool: null,
    authPool: fakeAuthPool,
    sessionSecret: 'test-secret-not-for-production',
    updatePackageDir: dir,
  });

  const info = await app({ method: 'GET', pathname: '/app/update', headers: {} });
  assert.equal(info.status, 200);
  assert.equal(JSON.parse(info.body).data.latest.versionCode, 20261123);

  const betaInfo = await app({ method: 'GET', pathname: '/app/beta/update', headers: {} });
  assert.equal(betaInfo.status, 200);
  assert.equal(JSON.parse(betaInfo.body).data.latest.fileName, 'beta.apk');

  const apk = await app({ method: 'GET', pathname: '/app/download', headers: {} });
  assert.equal(apk.status, 200);
  assert.ok(Buffer.isBuffer(apk.body), 'APK 必须是 Buffer，不能被塞进 JSON 信封');
  assert.deepEqual(apk.body, apkBytes);

  const betaApk = await app({ method: 'GET', pathname: '/app/beta/download', headers: {} });
  assert.equal(betaApk.status, 200);
  assert.deepEqual(betaApk.body, Buffer.from('BETA-BYTES'));
});

test('路由表标记：四条都 public，两条下载额外 raw', () => {
  const routes = buildRoutes({
    checkUpdate() {}, downloadApk() {}, checkBetaUpdate() {}, downloadBetaApk() {},
  });
  for (const p of ['/app/update', '/app/download', '/app/beta/update', '/app/beta/download']) {
    assert.equal(routes.find((r) => r.path === p)?.public, true, `${p} 必须公开`);
  }
  assert.equal(routes.find((r) => r.path === '/app/download').raw, true);
  assert.equal(routes.find((r) => r.path === '/app/beta/download').raw, true);
  assert.equal(routes.find((r) => r.path === '/app/update').raw, undefined);
  assert.equal(routes.find((r) => r.path === '/app/beta/update').raw, undefined);
});
