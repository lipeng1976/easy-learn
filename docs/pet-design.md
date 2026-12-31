# 萌宠功能设计（唯一来源）

> **本文档是萌宠口径的唯一来源。** 主体内容自 `db/migrations/046~049` 迁移头注搬入
> （2026-12-30 整理），迁移文件已改为指向本文档。
> **别从代码反着写第二份副本** —— 那只会变成第二份会漂的文档（教训见
> `需求规格说明书.md` v1.1 数字表 12 行漂 11 行，`open-items.md` B40）。
> 本文内所有数字与结构均为 2026-12-30 对照代码逐一核实；核实方式随条目标注。

---

## 1. 功能现状

- **4 只宠物**：猫玲薇（`cat`）→ 猫小九（`xiaojiu`）→ 萌小妞（`mengxiaoniu`）→ 蛋小粉（`danxiaofen`）。
  按列表展示顺序；2026-12-26 起「冰雪小九」下线，由「猫小九」顶替其位置（`frontend/lib/pet/data/pet_defs.dart` 头注）。
- **15 条技能**（必杀技）：客户端 `lib/pet/data/skills.dart` 与服务端目录 `backend/data-service/scripts/pet-catalog.json`
  **双源一致**（各 15 条，2026-12-30 逐条核实）。
- **4 套换装**：`S0`（默认）/ `S1` / `S2` / `S3`。
- **规则**：领养一只 = **100 积分**（`adoptPoints`）；兑换一个必杀技 = **100 鱼干**（`skillFish`）。
  真值在 `pet-catalog.json` 的 `rules` 对象（见 §4）。
- **台词库**：`frontend/assets/data/pet-dialogue-library.json`，v1，共 **76 条**
  （adopt / daily / checkin / wrong / mood / picky / checkin_tone / read_aloud_praise 八个池，
  2026-12-30 逐池核实；2026-12-24 需求规格说明书 §9.5 定案）。**全硬编码、零 AI**；
  记忆槽占位符（如 `{name}` / `{streak}` / `{minutes}`），每条 ≤40 字。
  消费方：`lib/pet/data/dialogue_repository.dart` + `lib/pet/controllers/pet_controller.dart`。

## 2. 客户端结构（`frontend/lib/pet/`，共 32 个 dart 文件，2026-12-30 核实）

**4 个页面**（`lib/pet/pages/`）：

| 页面 | 职责 |
|---|---|
| `adopt_page.dart` | 领养入口（积分达标后可领养） |
| `pet_home_page.dart` | 宠物主页（喂食、互动、状态） |
| `pet_center_page.dart` | 宠物中心（多宠切换、换装） |
| `skills_page.dart` | 技能页（鱼干兑换、视频播放） |

其余 28 个文件为数据 / 服务 / 控制器，关键件：

- `data/skills.dart`、`data/pet_defs.dart`：内置兜底目录（云端目录不可用时的回退源）。
- `data/pet_catalog_store.dart`、`data/pet_cloud_sync.dart`：云端目录与状态同步。
- `data/pet_skill_video_source.dart`：`kSkillVideos` 静态清单（见 §5，**11 条**）。
- `data/dialogue_repository.dart`：台词库读取。
- `services/pet_skill_video_cache.dart`、`services/pet_skill_video_loader.dart`、
  `services/pet_soft_video_player.dart`、`services/pet_speech.dart`：视频缓存 / 加载 / 播放 / 语音。

**本地库 v37 多萌宠迁移**：`lib/services/local_database_service.dart:1445` ——
`pet_state` 主键从 `studentId` 变为 `(studentId, petId)`；老库升级路径由 `_migratePetStateMultiPet`
忠实还原历史 v37 形状（同文件 1455 行注释）。云端表（046）与此语义一致。

## 3. 服务端表结构（`db/migrations/046~048`）

### 3.1 `pet_state` + `pet_ledger`（046，家庭数据）

**为什么上云**（046 头注原文）：原先两表只在本机 SQLite，但领养扣的积分在云端 `point_ledger` ——
同一账号换一台手机，积分少了，猫却「没领养」（2026-12-26 用户报：不同手机进去同一个账号，
有的正常有的不正常；覆盖安装后也看到未领养）。**凡是用账号资产换来的东西，必须跟着账号走。**

口径：

- 表结构对齐客户端 pet_state / pet_ledger 的 camelCase 字段（下划线列名，
  由 `mapper.rowToApi` 转 camelCase 回传，客户端零改写直接 `fromMap`）。
- `pet_state` 一学生多只，主键 `(student_id, pet_id)`，v37 多宠物语义不变。
- `pet_ledger` 追加式，`id` 为客户端生成的确定性主键（幂等 `on conflict do nothing`）。
- 积分不在这里：仍归 `point_ledger`；这里只有宠物状态与鱼干流水。
- **RLS**：`student_id = ANY(app.visible_students)`，只给家长/本人的可见集合；跨家庭读写被策略挡住。
- 时段字段（`daily_quota_date` / `adopted_at` / `created_at`）都是客户端本地时间串，
  原样存 TEXT，不做时区换算。

### 3.2 `pet_skill_video`（047，部署级共享内容）

**为什么上服务端**（047 头注原文）：9 个技能视频（合计约 30MB）原先躺在
`frontend/assets/skills/` 里被 pubspec 整个打进包：包体积被视频吃掉，而这 9 段视频
只有「已解锁该特技并点播放」时才用得上；换一段素材就要重新出包。
用户 2026-12-26 定：「不要打包到 pkg 包里，只有解锁了特技才首次去加载，
缓存的本机，如果本机没缓存，那就再次从服务端下载播放」。

口径：

- **部署级共享内容**：一技能一行，所有家庭读同一份字节。主键就是 `skill_id`，
  **没有 student_id 列** —— 按学生复制 9 行纯浪费。
- **不开 RLS**。可见性由路由层收口：`requireVisibleStudent(ctx.visibleStudents, query.studentId)`
  越界 403，再按 skill_id 取行。与 pet_state 的「RLS + 可见集合」双保险不同，
  这里内容与学生无关，**只有一道闸，是刻意的**。
- `storage_key` 走既有 imageStore 键格式（`<YYYYMMDD>/pet_skills/<uuid>.mp4`）：
  `SERVER_KEY_PATTERN` 只认三段，上传时 studentId 传 `'pet_skills'`，
  经 `safeSegment` 原样保留（只有含斜杠的多段路径才会被压平）。
- 上传走 PUT raw 字节 + `store.put`；读取有两条：
  - `GET /data/pet/skill-video/sign` —— 对象存储签名直读（视频流式播放、不落内存）；
  - `GET /data/pet/skill-video/file` —— raw 字节回落（fs 后端 / 不支持直读时）。
- 客户端拿到字节后缓存在应用支持目录，命中就不再发请求（LRU 上限）。

### 3.3 `pet_catalog` + `pet_asset` + `rules_json`（048/049，部署级共享）

**为什么上服务端**（048 头注原文）：2026-12-27 实测 APK 从 76.03MB 涨到 104.91MB，
增长 28.9MB 全部来自 `frontend/assets/images/` 下 48 张萌宠图片（26.86MB）。视频已在 047 移除。
同时宠物定义 / 技能清单 / 换装清单仍写死在 Dart 里，后台新增萌宠或必杀技必须改代码重新发版。
用户 2026-12-27 定：图片与视频都放服务端，后台新增萌宠后 app 根据后台数据刷新；
**没有视频的必杀技不显示在界面**；后台增加必杀技后前台从数据加载。

口径：

- `pet_catalog` 部署级共享（**一部署一行，id=1**），与 047 一样**不开 RLS**；
  可见性由路由层 `requireVisibleStudent(ctx.visibleStudents, query.studentId)` 收口。
  `pets_json` / `skills_json` / `outfits_json` 存完整定义数组，字段与客户端
  PetDef / SkillDef / OutfitDef 的 camelCase 对齐，路径统一为「资源键」
  （如 `猫玲薇/猫玲薇.png`，**不带 `assets/images/` 前缀**）。
- `pet_asset` 按资源键一图一行，`storage_key` 走既有 imageStore 键格式
  （`<YYYYMMDD>/pet_assets/<uuid>.png`），与 047 的 `pet_skills` 段并列。
- 上传仍走运维脚本（`scripts/tools/upload-pet-assets.mjs`）直连 PG + `store.put`，
  **不做 HTTP 写接口**（本机部署无管理员体系）。客户端只读：
  `GET /data/pet/catalog` 与 `GET /data/pet/asset/file`。
- 表空 / 未迁移时只读路由返回 **version=0 空目录**，客户端静默回退内置兜底，
  不弹错、不拖垮主流程。
- `rules_json`（049，2026-12-27 虫子定）：积分复原后「重新开始启用萌宠功能」，
  规则不再写死在客户端。真值 = `backend/data-service/scripts/pet-catalog.json` 的 `rules`
  对象，由 `npm run upload:pet-assets` 写入 `pet_catalog.rules_json` 并递增 version；
  客户端加载萌宠模块时读 `GET /data/pet/catalog` 的 `rules` 覆盖兜底值。
  列默认值与配置一致；列为空或表未迁移时路由回退同一组默认值（100/100），静默降级不报错。

## 4. 规则真值与上传

- 真值文件：`backend/data-service/scripts/pet-catalog.json`（`pets` / `skills` / `outfits` / `rules` 四键，
  2026-12-30 核实：4 宠物 / 15 技能 / 4 服装 / `{adoptPoints:100, skillFish:100}`）。
- 上传命令（`backend/data-service/package.json`）：
  - `npm run upload:pet-assets` —— 图片 + 目录 + 规则（`scripts/tools/upload-pet-assets.mjs`，
    素材默认目录 `D:/easy_learn_home/tmp/pet_assets_staging`；version 自增）；
  - `npm run upload:pet-videos` —— 技能视频（`scripts/upload-pet-skill-videos.mjs`）。

## 5. 技能视频清单：9 → 11 的演进（重要）

047 头注写「9 个技能视频」，那是**落地当时的数字**。现状清单 **11 条**，
服务端 `SKILL_VIDEOS`（`backend/data-service/src/routes/pet.js:238`）与客户端
`kSkillVideos`（`frontend/lib/pet/data/pet_skill_video_source.dart:65`）逐字对齐、无重复，
判据在 `backend/data-service/test/pet.test.js:230`（「11 条，无重复」+ 双端技能 id 集合相同）。
skillId 4/5/7/8/9（猫玲薇）、10/11（猫小九）、12/13（萌小妞）、14/15（蛋小粉）。
**改清单必须双端同改**，否则：只加服务端则客户端不知道要请求；只加客户端则请求回来 404。

## 6. 服务端路由（`backend/data-service/src/app.js`，10 条，2026-12-30 核实）

| 路由 | 方法 | 对应迁移 |
|---|---|---|
| `/data/pet/sync` | GET | 046 |
| `/data/pet/state` | PUT | 046 |
| `/data/pet/ledger` | POST | 046 |
| `/data/pet/skill-videos` | GET | 047 |
| `/data/pet/skill-video` | PUT（raw 字节） | 047 |
| `/data/pet/skill-video/sign` | GET | 047 |
| `/data/pet/skill-video/file` | GET（raw 回落） | 047 |
| `/data/pet/skill-video/diagnostic` | POST | 047 |
| `/data/pet/catalog` | GET | 048/049 |
| `/data/pet/asset/file` | GET（raw） | 048 |

10 个导出函数（`src/routes/pet.js`）全部走 `requireVisibleStudent` 单闸。

## 7. 判据（`backend/data-service/test/pet.test.js`）

盯两类「静默不对」（漂了不报错，只表现为「点播放永远黑屏」「换了手机猫没了」）：

1. **状态云同步（046）**：越界 studentId 403、upsert 字段落库、流水幂等。
2. **技能视频（047）**：清单口径（11 条双端对齐）、签名直读不可用时的三种失败 reason、
   raw 字节与上传字节逐字节相同、越界 studentId 403。

## 8. 现状核查（2026-12-30）

- `frontend/assets/images/` 与 `frontend/assets/skills/` **已空（0 文件）** ——
  这是「资产移出仓库」的证据（047/048 口径落地），不是丢失；内置兜底定义仍在
  `lib/pet/data/*.dart`（`pet_defs.dart` 里的 `assets/images/...` 路径仅在兜底时引用）。
- 客户端 `frontend/lib/pet/` 32 个 dart 文件；4 页面见 §2。
