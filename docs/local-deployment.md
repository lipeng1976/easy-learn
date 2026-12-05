# 本机后台部署与看门狗（2026-11-21 切换后）

本仓是**唯一源码真值**。本机后台（数据服务、AI 网关）已从旧工程切到本仓 `backend/`，
数据库、附件、配置、日志与看门狗仍留在 `D:\easy_learn_home`。两套目录的分工如下：

| 目录 | 职责 | 是否进 git |
|---|---|---|
| `D:\workbuddy-project\handover\easy-learn\` | 前端 / 后端 / DB / 文档全量源码；`--dart-define` 构建客户端 | ✅ 本仓 |
| `D:\easy_learn_home\` | PostgreSQL 数据目录、附件、config/*.env、备份、日志、watchdog 脚本 | ❌ 本机运行数据 |
| `D:\workbuddy-project\projects\easy_learn_db\` | 旧工程，**只读参照**；保留依赖目录供本机联接使用 | ❌ 不再提交 |

## 1. 启动链路

```
启动文件夹\easylearn-watchdog.cmd
  └─ node watchdog-supervisor.mjs      常驻；watchdog 退出 5s 后重开
       └─ node watchdog.mjs            每 10s 探活，连续 3 次失败就杀 PID 重起
            ├─ PostgreSQL :5433        TCP 探活；PGDATA/二进制都在 easy_learn_home
            ├─ 数据服务 :8788           cwd = <本仓>\backend\data-service
            ├─ AI 网关 :8787            cwd = <本仓>\backend\ai-gateway
            └─ frpc                    公网 13390/13391 → 本机 8788/8787
```

判据是**业务端点**而非进程存在：进程活着但事件循环卡死时，进程判据会报「一切正常」。
两个 node 服务用 `detached:true` 启动，所以重启看门狗不会连带杀掉它们。

## 2. 改了什么（2026-11-21）

| 文件 | 改动 |
|---|---|
| `D:\easy_learn_home\watchdog.mjs` | `PROJ` 默认值 → 本仓；`cwd` 拼接 `serverless` → `backend`；env 仍读 `ROOT/config/*.env` |
| `D:\easy_learn_home\easylearn-watchdog.cmd` | 显式设 `EASYLEARN_PROJ`，并保留 CRLF |
| `D:\easy_learn_home\start-backend.cmd` | `PROJ` 与 `cd /d` → 本仓 `backend/data-service` |
| `D:\easy_learn_home\start-gateway.cmd` | 同上 → `backend/ai-gateway` |
| `D:\easy_learn_home\start_8788.cjs` | 硬编码 `CWD` → 本仓 `backend/data-service` |

**数据库一行没动**：`config/local.env` 里的 `PGHOST/PGPORT/PGUSER/PGPASSWORD/PGDATABASE`
仍指向原有库，新代码从同一组变量读；会话密钥仍是两服务同一把 `AI_SESSION_SECRET`。

## 3. 依赖目录联接（重要）

`backend/data-service/src/db.js` 用 `import pg from 'pg'`，本仓不提交 `node_modules`。
本机用目录联接复用旧仓库已装好的依赖：

```
目标（真实内容）：D:\workbuddy-project\projects\easy_learn_db\serverless\data-service\node_modules
联接（本仓内）  ：D:\workbuddy-project\handover\easy-learn\backend\data-service\node_modules
```

重建命令（**仅本机**，旧仓库被清理或服务报 `ERR_MODULE_NOT_FOUND: pg` 时执行）：

```powershell
New-Item -ItemType Junction `
  -Path 'D:\workbuddy-project\handover\easy-learn\backend\data-service\node_modules' `
  -Target 'D:\workbuddy-project\projects\easy_learn_db\serverless\data-service\node_modules'
```

- `ai-gateway` 零第三方依赖，不需要联接。
- `scripts/verify.mjs` 的遍历显式跳过 `node_modules`，联接存在时自检仍全绿。
- 联接被 `.gitignore` 忽略，`git status --ignored` 会显示它是**预期行为**。
- 若要彻底独立：先删联接，再在 `backend/data-service` 执行 `npm install`（包版本见其 `package.json`）。

## 4. 日常操作

- **改了本仓后端代码**：杀掉 8787/8788 的监听 PID，看门狗约 25–35s 后用新代码拉起。
  日志 `D:\easy_learn_home\logs\watchdog.log` 会出现
  `▶ 已启动 pid=…（cwd=D:\workbuddy-project\handover\easy-learn\backend\…）`。
- **改了 watchdog / 启动脚本本体**：这些脚本的运行真值在 `D:\easy_learn_home`（部署目录，
  非源码目录）。改完需重启 watchdog 进程；外层 supervisor 会自动拉起新版。
- **改环境变量**：只改 `D:\easy_learn_home\config\local.env` / `ai.env`，不要改本仓
  `.env.example`（那是占位示例）。改 `AI_SESSION_SECRET` 必须两边同时改且两服务重启。
- **换源文件根目录**：设 `EASYLEARN_PROJ` 环境变量；这是唯一开关，不要满仓搜路径硬改。

## 5. 回滚（保留退路）

旧工程 `projects/easy_learn_db` 只读保留，未删任何文件。回滚步骤：
在 `easylearn-watchdog.cmd` 里把 `EASYLEARN_PROJ` 改回 `D:\workbuddy-project\projects\easy_learn_db`，
杀 watchdog 让 supervisor 重起，再杀两个 8787/8788 进程即可。
数据库、附件、配置、FRP 全程不用动 —— 这也是「源码与运行数据解耦」的直接收益。

## 6. 2026-11-21 切换验收（真跑）

| 项 | 结果 |
|---|---|
| 新目录独立端口 18788 用原有 `local.env` 起服务 | `/health` 200，`instanceId=easylearn-home-36148178` |
| 新目录 `createPool` 连原有库 | `current_user=app_rls`，43 张表；RLS 未设身份 0 行（fail-closed） |
| 重启 watchdog | supervisor 用新配置拉起 `pid=60072` |
| 杀两个旧服务后恢复 | 约 **25s** 恢复；日志 cwd 明确为本仓 `backend\...` |
| 本机 health | `:8788/health` 200、`:8787/ai/health` 200，instanceId 与切换前一致 |
| 公网 FRP | `8.138.227.136:13390/health` 与 `:13391/ai/health` 均 200；FRP 4s 后恢复探活 |
| 业务端点 | `GET /auth/me` 无票据 → 401；`POST /auth/login-wechat` → 501（路由表与鉴权链路正常） |
| 本仓 `npm run verify` | 12 项全绿；联接存在时不误报 |

> 切换前已把 5 个部署脚本备份到
> `D:\workbuddy-project\handover\_backup-local-deploy-20261121\`（无密钥）。

## 7. 客户端 APK：用新目录出包（2026-11-21 真跑）

**命令（仓库根执行，本机版·FRP）：**

```bash
node scripts/tools/build-local-apk.mjs \
  --host 8.148.205.208 --data-port 13390 --ai-port 13391 \
  --instance-id easylearn-home-36148178 --out
```

- 脚本已按移交后的布局修正：`scripts/tools/` 为脚本目录，**Flutter 项目根是 `frontend/`**。
  `build-local-apk.mjs` 与 `make-app-icon.mjs` 都从这里定位 `android/`、manifest、
  `network_security_config.xml` 和 Gradle；旧布局那套 `resolve(here, '..')` 会指到
  `scripts/`，补丁全部打空。
- `--out` 把 APK 另存到 `D:\easy_learn_home\dist\easy-learn-local-<host>-<时间>.apk`；
  构建产物本体在 `frontend/build/app/outputs/flutter-apk/app-release.apk`。
- `--data-port/--ai-port` **不能省**：FRP 对外是 13390/13391，脚本默认 8788/8787
  （那是本机直连端口，手机上不通）。`--instance-id` 与 `config/local.env` 一致，
  客户端探测 `/health` 时会核对它，防止连到同网段别人的机器。

**签名材料**（按规则不入库，复制自旧工程，仅本机使用）：

```
projects/easy_learn_db/android/key.properties          → frontend/android/key.properties
projects/easy_learn_db/android/app/release-keystore.p12 → frontend/android/app/release-keystore.p12
```

新包与 `easy-learn-local-20261028.apk` 的 v2 签名证书 SHA-256 完全相同
（`5E:45:01:5D:…:9C:D3:83`），所以能**直接覆盖安装**，不必先卸载、不会丢数据。
构建日志里没有「release 但用 debug key」警告，即 Gradle 确实读到了发布签名。

**本次验收：** 预检（FRP 两个 health 200 + 实例标识一致）→ 图标补丁（绿色采样
`rgb=58,217,160`）→ 应用名「伴学·本机」→ 包名 `cn.easylearn.app.local` →
release 构建 248s → 包内 `lib/*/libapp.so` 三个 ABI 都含两个 FRP 地址与实例标识 →
`npm run verify` 12 项全绿。产物 SHA-256
`0dc249c25fcc8995371606049e41437619df1ed09c3985d933bd916cd33bc84a`。

> `npm run verify` 的禁入项/大文件/绝对路径扫描现在以 **git 会跟踪的文件**为准
> （`git check-ignore`），因此 `frontend/build/`、`frontend/.dart_tool/`、签名材料
> 这些本机产物存在时不会误报；未忽略的 `fake.env.prod` 仍会立刻把禁入项判红。

## 8. 前台自我更新：正式 / 测试双通道（2026-11-26 建，11-29 改造）

**目标**：开发过程中每次打包只出**测试版本**（`1.0.0-beta+时间戳`），客户端**不提示**，
要验证必须手工点；只有明确要求「打正式版本 APK」时才加 `--stable` 重新构建正式包
（`1.0.0+时间戳`），那时已装客户端启动自动收到升级提示。
任何情况下都不后台自动下载、不静默安装。

### 8.1 两条通道 = 两份清单（互不回落）

| 通道 | 清单 | 检查端点 | 下载端点 | 谁会触发 |
|---|---|---|---|---|
| **正式 stable** | `manifest.json` | `GET /app/update` | `GET /app/download` | 冷启动自动检查 + 个人页「版本更新」 |
| **测试 beta** | `manifest-beta.json` | `GET /app/beta/update` | `GET /app/beta/download` | **只有**个人页「测试版本验证」手工点 |

- 四条都是公开路由（`public: true`）：旧版可能因 bug 登不进去，更新检查必须在登录前可用。
  两个下载端点 `raw: true`（APK 74MB 不能包进 JSON 信封）。
- 每条通道**只读自己的清单**、只下自己清单点名的 APK。`fileName` 必须裸名 + `.apk`，
  挡 `../` 穿越；清单不完整（versionCode=0 / sha256 非法 / 无文件名）一律回 `available:false`。
- 缺目录 / 缺清单 = 静默 `available:false`，不弹红条、不抛异常（ima 那条硬规矩）。
- ⚠️ **绝不回落**：测试通道没配时不能去读正式清单，正式通道也不能读测试清单。
  后者一旦发生，开发期每打一次包就会让所有客户端弹升级，而界面完全正常。
- `manifest.json` 路径与旧版客户端逐字一致 ⇒ **没升级过的旧包只在正式发布时收到提醒**，
  不会被测试包打扰。
- 清单只回 7 个契约字段（versionCode / versionName / changelog / fileName / size /
  sha256 / publishedAt）；清单里的 `channel` 字段只给人工核对，不下发。
- 本机 `D:\easy_learn_home\config\local.env` 加 `UPDATE_PACKAGE_DIR=D:/easy_learn_home/app-updates`。
  改完要重启数据服务（看门狗会拉起）。

### 8.2 发布流程

```bash
# ① 日常开发：构建 + 只发测试通道（默认行为）
node scripts/tools/build-local-apk.mjs --host <IP> --data-port 13390 --ai-port 13391 \
  --changelog "本次要验证的改动"
#    → versionName=1.0.0-beta+202611291200，写 manifest-beta.json，客户端不提示

# ② 验证设备上手工点：个人页 →「测试版本验证」→「检查测试版本」→ 下载并安装
#    （这张卡片 initState 一个请求都不发，也不会自动弹窗）

# ③ 验证通过、明确要发正式版时：同一条命令加 --stable，重新打一份正式包
node scripts/tools/build-local-apk.mjs --host <IP> --data-port 13390 --ai-port 13391 \
  --stable --changelog "正式版 1.1"
#    → versionName=1.0.0+202611291200，写 manifest.json，已装客户端下次启动收到提示
```

- 两个通道的差异是**显式开关**，不是默认结果的副产品：

  | | 测试（默认） | 正式（`--stable`） |
  |---|---|---|
  | versionName | `1.0.0-beta+时间戳` | `1.0.0+时间戳` |
  | 清单 | `manifest-beta.json` | `manifest.json` |
  | 烧入通道 | `APP_UPDATE_CHANNEL=beta` | `APP_UPDATE_CHANNEL=stable` |
  | 客户端行为 | 只有手工点「测试版本验证」 | 冷启动自动提示 |

- 正式包文件名带 `-stable` 后缀（`…-<时间戳>-stable.apk`），同一分钟各构建一次也不会互相覆盖。
- `--no-publish` 可只构建不发布，`--update-dir` 可换目录。
- 云版 / 老包没烧 `APP_UPDATE_CHANNEL` ⇒ 按正式版处理，行为与改动前一致。
- ⚠️ **首台设备要先手工装一次带测试入口的新包**（USB / 局域网传文件都行）。
  线上 11-29 那个正式包里还没有「测试版本验证」卡片，它只能走正式通道。
- 🔴 **「测试版本验证」卡片只在本机是测试构建时出现**（`APP_UPDATE_CHANNEL=beta`）。
  它没挂进个人页时**不报任何错**：上面那张「版本更新」走正式通道，而正式清单比测试包旧，
  于是一直显示「当前已是最新版本」、按钮是灰的 —— 表现就是「测试包不能更新了」
  （2026-12-03 实际发生过一次，卡片在改个人信息页时被删掉了）。
  `scripts/verify.mjs` 第 13 段有一条静态契约盯着 `profile_page.dart` 里的这张卡。

### 8.3 客户端提示规则（`UpdateController.shouldPromptStable`）

| 情况 | 弹窗？ |
|---|---|
| 正式清单 versionCode **大于**已装 | ✅ 弹（正式包、测试包都弹） |
| 正式清单 versionCode **小于**已装 | ❌ 不弹（Android 拒绝降级覆盖安装） |
| 相等 + 装的是正式包 | ❌ 不弹 |
| 相等 + 装的是测试包 + **是另一份包** | ✅ 弹「装回正式版」 |
| 相等 + 装的是测试包 + **清单指向的就是这个包** | ❌ 不弹 |

⚠️ 最后一条靠 `versionName` 相等识别。正常流程下正式包是重新构建的、versionCode
必然更大（走第 1 条），这条只在版本码撞车或清单被手工改过时兜底 —— 否则会
**每次启动都弹一次**。后来出了更新的正式版时走第 1 条，测试用户照样收得到提醒。

其余链路不变：下载走 `http.StreamedResponse` 流式写 `getTemporaryDirectory()`，
按 sha256 校验（失败删坏包，否则下次被相同大小骗过不再重下）；主地址失败切 FRP 备用；
安装走 `MethodChannel('cn.easylearn.app/updater')` → `FileProvider` + `ACTION_VIEW`。
**卓易通容器能否拉起安装器未实测**：失败时显示 APK 完整路径让人去文件管理器点装，
绝不把「intent 发出去」说成「装好了」。

### 8.4 验收（真跑）

- 服务端 `node --test test/app_update.test.js`：**10/10 绿**。证伪：临时让 beta 通道
  误读 `manifest.json`，恰好 4 条双通道判据红、其余 6 条仍绿。
- 前端 `flutter test` 三个文件（app_update / update_card / update_channel）：**25/25 绿**，
  含「真实 app 路径不注入 controller 时自动注册 beta 实例」那条。
  证伪三轮：① 让 `BetaUpdateCard` 偷偷自动检查 → 3 条测试卡片判据全红、正式卡片 3 条仍绿；
  ② 默认写 `manifest.json`（去掉通道分流）→ 恰好「默认发测试包」那条红；
  ③ 测试包版本名去掉 `-beta` → 同一条红。
- `flutter analyze` 本次 3 个文件 **0 issues**。
- 构建脚本 `--dry-run --no-probe` 两条通道各跑一次：
  默认 → `--build-name=1.0.0-beta+202611290338`、`APP_UPDATE_CHANNEL=beta`、发布通道测试；
  加 `--stable` → `--build-name=1.0.0+202611290338`、`APP_UPDATE_CHANNEL=stable`、发布通道正式。
  两次补丁全部还原，`git status` 前后无差异。
- **真 HTTP（本机 8788，需 `--noproxy '*'` 绕开本机代理）**：`GET /app/update` 200 且仍回
  11-29 那份正式清单（`versionCode=1795913357`，一字未改）；`GET /app/beta/update` 200
  + `available:false`（测试清单尚未生成，静默降级）；`GET /app/beta/download` 404；
  反面：不存在路径 404、不带票的 `/data/bootstrap` 401 —— 新端点已加载且鉴权链未受影响。
  ⚠️ 正式通道清单文件本身保持 11-29 原样，直到第一次明确打正式包（`--stable`）。
- 历史（11-26 单通道版）：服务端 7 条 + 客户端 7 条真跑通过；真 HTTP
  `GET /app/update` 回 200、`GET /app/download` 回首字节 `PK`；`npm run verify` 12 项绿。
  11-29 换 IP 后的正式包验收记录在 §10。

**已知历史遗留**（非本次引入，未改）：`npm test` 的 `quota-positions` 判据、
前端 5 条跨栈对照/批处理测试仍读迁移前路径（`serverless/...`、`lib/...`、`tools/`），
因此全量套件里有 6 条红；本次新增判据独立全绿。
另：当前工作区在途的「朗读打卡」功能有 3 条 `flutter analyze` error
（`ReadAloudRepository.downloadReadAloudAudio` / `uploadReadAloudAudio` 三个类缺实现），
与本次更新通道改动无关，未顺手修。

## 9. 登录留痕（030）

每次**成功**登录写一行到 `login_log`：账号（手机号）、时间、来源 IP、UA 摘要、方式
（`password` / `register`）。失败登录不写。

- 迁移：`db/migrations/030_login_log.sql`（本机库已应用；表 32）。
- 迁移：`db/migrations/031_point_behavior.sql`（行为扣分配置表；本机库已应用；表 33）。端点 `/data/points/behaviors`、`/data/points/behaviors/delete`；扣分仍走 `/data/points/earn`（负数流水）。客户端 DB v33。
- 写入：`auth.login` / `auth.register` 在**发 token 的同一个事务**里写，
  不会出现「日志说登录成功、会话却没发出去」的幽灵记录。
- IP：优先 `X-Forwarded-For` 第一段 → `X-Real-IP` → socket 地址（最多 64 字符）。
  ⚠️ **FRP 是纯 tcp 转发，不带转发头**，所以公网 `/auth/login` 记的是 `127.0.0.1`；
  这是部署事实，不是 bug。要真实公网 IP 得改 FRP 为 http/proxy protocol 或前置 https 网关。
- 权限：`app_auth`（BYPASSRLS）**只有 INSERT**，`assertAuthRoleScoped()` 会断言它没有
  SELECT/UPDATE/DELETE —— 否则未登录连接能读改所有人的登录历史，且功能测试全绿无症状。
  用户查自己的用 `app_rls`（RLS policy `user_id = app.user_id`）；全表审计用 `easylearn_admin`。
- 判据：`auth.test.js` 新增 2 条（成功写/失败不写、转发头与 socket 兜底）。
  证伪：注释掉 `recordLogin` 的密码登录调用，「成功登录写账号/时间/IP/UA」变红。
- 真 HTTP 实测：本机带 XFF 登录 → `ip=203.0.113.55`；公网 FRP 登录 → `ip=127.0.0.1`。

## 10. 2026-11-29 公网入口换 IP（8.138.227.136 → 8.148.205.208）

- 切换确认：新 IP 的 `:13390/health` 与 `:13391/ai/health` 均 200，`instanceId=easylearn-home-36148178`
  与 `config/local.env` 一致；旧 IP 已不可达。FRP 端口仍是 13390/13391，没动服务端。
- 重新出包（FRP 端口不能省）：

  ```bash
  node scripts/tools/build-local-apk.mjs \
    --host 8.148.205.208 --data-port 13390 --ai-port 13391 \
    --instance-id easylearn-home-36148178 --out \
    --changelog "公网地址改为 8.148.205.208；心愿按申请时间排序；行为扣分入口改为带文字按钮"
  ```

- 产物：`D:\easy_learn_home\dist\easy-learn-local-8.148.205.208-202611290049.apk`
  （74.4 MB / 78,004,023 字节，versionCode `1795913357`，
  sha256 `ca65854a209fb1f071e2788ef7aa0c9ebb6b0b4b7b172a3a751b78e45fd2cf66`），
  已同时发布到 `app-updates/manifest.json`。包内启动图标 5/5 张为绿色系，
  包名 `cn.easylearn.app.local`、应用名「伴学·本机」不变。
- **包内证伪**：三个 ABI 的 `libapp.so`（dart-define 烧进去的地址）和二进制白名单
  `res/8G.xml`（明文 HTTP 放行）都命中新 IP；**旧 IP 在整个 APK 里一条都没有**。
  跑判据时同时带随机反面对照，排除「判据读空文件却全绿」。
- 真 HTTP：`GET /app/update` 回 `versionCode=1795913357`；`GET /app/download` 回 200 +
  `application/vnd.android.package-archive` + 78,004,023 字节，下载后 sha256 与清单一致。
  ⚠️ 74 MB 经 FRP 约 21s 下完；验证时 `curl --max-time` 别设 60s 以下 ——
  第一次设 60s 只收到 26 MB 就被截断，看着像服务端坏了，其实是**验证命令超时**。
- 仓库白名单不留构建机痕迹：构建前先清掉上次残留的旧 IP 行，构建脚本的
  15 个临时补丁文件全部按原始字节还原；`git diff` 只剩「删掉旧 IP 白名单」两行。
- 上面第 6/8 节里的旧 IP 是当时的历史验收记录，保持原样；第 7 节命令示例已换成新 IP。

## 11. 2026-11-29 朗读打卡上线：录音权限 + 数据服务重启

- **数据服务原先是旧进程**：`/data/read-aloud/logs|materials|audio` 在 8788 与 13390 上都回 **404**
  —— 新路由根本不在内存里（`404` = 旧进程，`401` = 已加载）。杀掉 `dev-server.js`（PID 65544）
  让看门狗拉一次，约 80s 后 `/health` 200，三个端点全部变 **401**。这才是"功能其实没上线"的真相：
  HTTP 200 页面、APK 正常、就是接口 404。
- **权限**：`main` 变体显式声明 `RECORD_AUDIO`（record 插件也会合并进来，但那是看不见的约定），
  运行时申请走 `record` 的 `hasPermission()`（默认 `request: true`）。iOS 补 `NSMicrophoneUsageDescription`。
  判据 `frontend/test/native_config_test.dart`（7 条）。
- **产物**（测试通道，正式清单未动）：

  ```
  D:\easy_learn_home\dist\easy-learn-local-8.148.205.208-202611290333.apk
  78,233,755 字节 · versionCode 1795923214 · sha256 c0ff900205ed1d5cc9c3d0daec2f19175e3598ebed79f6df10a03169b5966677
  ```

- **包内证据**（不看中间产物、直接读 APK）：
  `aapt dump permissions` 输出含 `android.permission.RECORD_AUDIO`；
  合并清单 `build/app/intermediates/merged_manifests/release/.../AndroidManifest.xml:31` 同。
  ⚠️ 上一次 `08:53` 那版**没有**这条 —— 它的合并清单里只有 INTERNET / REQUEST_INSTALL_PACKAGES /
  ACCESS_NETWORK_STATE / WAKE_LOCK。所以"权限有没有进包"必须看**这一次**的清单，不能沿用旧结论。
- 判据：前端 `read_aloud_controller_test.dart` 12 条（四条失败路径 + 录音中返回），
  证伪两轮：去掉 stop 失败里的 `_abort()` ⇒ 恰好「stop 抛错」红；`canPop` 改 true ⇒ 恰好
  「正在录音」红。后端全量 `530`：`529` 绿 + 1 红，红的是 `deploy-entry.test.js:434`
  读 `lib/services/data_config.dart` 少一层 `frontend/` —— 本次补上，该文件 38/38 全绿。
- ⚠️ **仍未经真机验证**：卓易通容器是否把宿主麦克风透给 APK，没有实测结论。
  装上 11:33 这版、在「计划 → 朗读打卡」点开始，看到系统授权框才算通过。
