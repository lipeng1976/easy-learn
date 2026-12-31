-- 049 萌宠规则上后台（部署级共享，随 pet_catalog 一部署一行下发）
--
-- 2026-12-27 虫子定：积分复原后「重新开始启用萌宠功能」，规则不再写死在客户端：
--   · 领养一只萌宠 = 100 积分（adoptPoints）
--   · 兑换一个必杀技 = 100 鱼干（skillFish）
-- 规则真值是 backend/data-service/scripts/pet-catalog.json 的 `rules` 对象，
-- 由 `npm run upload:pet-assets` 写入 pet_catalog.rules_json 并递增 version；
-- 客户端加载萌宠模块时读 GET /data/pet/catalog 的 `rules` 覆盖兜底值。
--
-- 默认值与配置一致；列为空或表未迁移时路由回退同一组默认值，静默降级不报错。
--
-- 本头注口径已于 2026-12-30 搬入 docs/pet-design.md（唯一来源）。

ALTER TABLE pet_catalog
  ADD COLUMN IF NOT EXISTS rules_json JSONB NOT NULL
  DEFAULT '{"adoptPoints":100,"skillFish":100}'::jsonb;

COMMENT ON COLUMN pet_catalog.rules_json IS
  '萌宠规则（adoptPoints 领养积分 / skillFish 必杀技鱼干），客户端从目录读取';
