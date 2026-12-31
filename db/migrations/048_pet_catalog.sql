-- 048 萌宠目录与图片资源上服务端（APK 不再内嵌萌宠立绘、技能清单由数据驱动）
--
-- ## 为什么现在要上服务端
--
-- 2026-12-27 实测：APK 从 76.03MB 涨到 104.91MB，增长 28.9MB 全部来自
-- `frontend/assets/images/` 下 48 张萌宠图片（26.86MB）。视频已在 047 移除。
-- 同时宠物定义 / 技能清单 / 换装清单仍写死在 Dart 里，后台新增萌宠或必杀技
-- 必须改代码重新发版。用户 2026-12-27 定：
--   · 图片与视频都放服务端，后台新增萌宠后 app 根据后台数据刷新；
--   · 没有视频的必杀技不显示在界面；
--   · 后台增加必杀技后前台从数据加载。
--
-- ## 口径
--
-- · `pet_catalog` 是**部署级共享内容**（一部署一行，id=1），与 047 一样不开 RLS；
--   可见性由路由层 `requireVisibleStudent(ctx.visibleStudents, query.studentId)` 收口。
--   pets_json / skills_json / outfits_json 存完整定义数组，字段与客户端
--   PetDef / SkillDef / OutfitDef 的 camelCase 对齐，路径统一为「资源键」
--   （如 `猫玲薇/猫玲薇.png`，不带 `assets/images/` 前缀）。
-- · `pet_asset` 按资源键一图一行，storage_key 走既有 imageStore 键格式
--   （<YYYYMMDD>/pet_assets/<uuid>.png），与 047 的 `pet_skills` 段并列。
-- · 上传仍走运维脚本（`scripts/tools/upload-pet-assets.mjs`）直连 PG + store.put，
--   不做 HTTP 写接口（本机部署无管理员体系）。客户端只读：
--   `GET /data/pet/catalog` 与 `GET /data/pet/asset/file`。
-- · 表空 / 未迁移时只读路由返回 version=0 空目录，客户端静默回退内置兜底，
--   不弹错、不拖垮主流程。
--
-- 本头注口径已于 2026-12-30 搬入 docs/pet-design.md（唯一来源，含日期与核实记录）。

CREATE TABLE IF NOT EXISTS pet_catalog (
  id           INTEGER PRIMARY KEY CHECK (id = 1),
  version      INTEGER NOT NULL DEFAULT 1,
  pets_json    JSONB NOT NULL DEFAULT '[]'::jsonb,
  skills_json  JSONB NOT NULL DEFAULT '[]'::jsonb,
  outfits_json JSONB NOT NULL DEFAULT '[]'::jsonb,
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE pet_catalog IS
  '萌宠目录（部署级共享，一部署一行；宠物/技能/换装定义，客户端按此刷新）';

CREATE TABLE IF NOT EXISTS pet_asset (
  asset_key   TEXT PRIMARY KEY,
  storage_key TEXT NOT NULL,
  mime_type   TEXT NOT NULL DEFAULT 'image/png',
  byte_size   INTEGER NOT NULL DEFAULT 0,
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE pet_asset IS
  '萌宠图片资源（部署级共享，资源键 → imageStore 对象）';
