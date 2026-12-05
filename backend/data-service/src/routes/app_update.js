import { readFileSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';

import { ApiError, ErrorCodes } from '../../../shared/errors.js';
import { binaryResponse } from '../http.js';

/**
 * 本机版 App 的更新端点（正式 / 测试两条通道）。
 *
 * ## 为什么两个端点都在这里，而不是复用 /data/*
 *
 * 更新检查发生在**登录之前**——用户可能因为旧版本 bug 根本登不进去。
 * 因此这四条必须是公开路由（`public: true`），不带会话也能取到版本清单。
 *
 * ## 两条通道刻意用两份清单，而不是一份里加字段
 *
 * - `manifest.json` = **正式**。路径与旧版客户端逐字一致，所以**没升级过的旧包**
 *   仍然只在正式发布时收到提醒，不会被开发过程中的测试包打扰。
 * - `manifest-beta.json` = **测试**。只有用户手工点「测试版本验证」才会去读它；
 *   启动时的自动检查**永远不碰**这条通道。
 *
 * 一条通道缺清单 = 那条通道「没有更新」，回 `available: false`。
 * 绝不让测试清单回落到正式清单、也不让正式清单回落到测试清单 ——
 * 那两种回落都会让「测试包不提示」这条规矩静默失效。
 *
 * ## 安全边界
 *
 * - `check*` 只回清单，**不列目录、不回绝对路径**：公网端点暴露目录结构是
 *   没必要的风险。
 * - `download*` 的文件名**只从本通道的 manifest 取**，且强制 `basename(name) === name`
 *   与 `.apk` 后缀，杜绝 `../../` 穿越；调用方传的 query 一律忽略。
 * - 清单里没写的文件一律 404，不做「目录下随便哪个 apk 都能下」的兜底。
 *
 * ## 「没这个能力时静默降级」
 *
 * 没配 `UPDATE_PACKAGE_DIR`、目录不存在或没生成 manifest 时，
 * 两条通道都回 `available: false`，客户端据此安静地不检查——
 * 不弹红条、不抛异常（用户对 ima 那套硬规矩，这里同样适用）。
 */
const CHANNELS = Object.freeze({
  stable: { manifestFile: 'manifest.json', label: '正式' },
  beta: { manifestFile: 'manifest-beta.json', label: '测试' },
});

function updateDirOrNull(dir) {
  if (!dir || typeof dir !== 'string') return null;
  return resolve(dir);
}

/** 读清单；没有任何异常向外抛——没配就是没有，不是故障。 */
function readManifestOrNull(dir, manifestFile) {
  const root = updateDirOrNull(dir);
  if (!root) return null;
  try {
    const raw = readFileSync(join(root, manifestFile), 'utf8');
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
    return parsed;
  } catch {
    return null;
  }
}

/**
 * 客户端能用的最小字段集。
 *
 * 刻意不把 manifest 原样回出去：清单是构建脚本写的，字段可能随工具演进，
 * 而客户端解析的是一份**契约**。契约只认这几个字段，多出来的既不回也不猜。
 * （清单里的 `channel` 只给人工核对用，不下发。）
 */
function publicManifest(manifest) {
  return {
    versionCode: Number(manifest.versionCode ?? 0),
    versionName: String(manifest.versionName ?? ''),
    changelog: String(manifest.changelog ?? ''),
    fileName: String(manifest.fileName ?? ''),
    size: Number(manifest.size ?? 0),
    sha256: String(manifest.sha256 ?? '').toLowerCase(),
    publishedAt: String(manifest.publishedAt ?? ''),
  };
}

function channelRoutes(dir, channel) {
  const { manifestFile, label } = CHANNELS[channel];

  async function checkUpdate() {
    const manifest = readManifestOrNull(dir, manifestFile);
    if (!manifest) return { available: false, latest: null };
    const latest = publicManifest(manifest);
    // 清单不完整时宁可说「没有更新」，也不要让客户端拿空版本码去比对——
    // 那会让每次启动都弹「有新版本」，却永远装不上。
    const usable = latest.versionCode > 0
      && latest.fileName !== ''
      && /^[0-9a-f]{64}$/.test(latest.sha256);
    return usable
      ? { available: true, latest }
      : { available: false, latest: null };
  }

  async function downloadApk() {
    const root = updateDirOrNull(dir);
    if (!root) {
      throw new ApiError(ErrorCodes.notFound, '这台部署没有配置更新包目录', { status: 404 });
    }

    // ⚠️ 只读**本通道**的清单。两个通道的 APK 放在同一个目录里，
    // 一旦这里串了清单，正式用户会下到测试包，而版本号校验看不出来。
    const manifest = readManifestOrNull(dir, manifestFile);
    const name = String(manifest?.fileName ?? '');
    if (!name || basename(name) !== name || !name.toLowerCase().endsWith('.apk')) {
      throw new ApiError(ErrorCodes.notFound, `${label}更新清单里没有有效的 APK 文件名`, { status: 404 });
    }

    let bytes;
    try {
      bytes = readFileSync(join(root, name));
    } catch {
      throw new ApiError(ErrorCodes.notFound, `${label}更新包文件不存在`, { status: 404 });
    }
    // 清单一 Exit=0 但文件被换过是最危险的静默失败：客户端 sha256 校验会挡下来，
    // 但服务端也在这里回一个头，让 curl / 浏览器一眼能看出来。
    return binaryResponse('application/vnd.android.package-archive', bytes);
  }

  return { checkUpdate, downloadApk };
}

export function createUpdateRoutes({ updatePackageDir = '' } = {}) {
  const stable = channelRoutes(updatePackageDir, 'stable');
  const beta = channelRoutes(updatePackageDir, 'beta');
  return {
    checkUpdate: stable.checkUpdate,
    downloadApk: stable.downloadApk,
    checkBetaUpdate: beta.checkUpdate,
    downloadBetaApk: beta.downloadApk,
  };
}
