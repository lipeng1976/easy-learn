-- 046 萌宠状态与鱼干流水上云（跨设备同账号一致）
--
-- ## 为什么现在要上云
--
-- 原先 pet_state / pet_ledger 只在本机 SQLite（客户端注释写明「只在本机」）。
-- 但领养扣的积分在云端 point_ledger —— 同一账号换一台手机，积分少了，
-- 猫却「没领养」（2026-12-26 用户报：不同手机进去同一个账号，有的正常有的不正常；
-- 覆盖安装后也看到未领养）。凡是用账号资产换来的东西，必须跟着账号走。
--
-- ## 口径
--
-- · 表结构对齐客户端 pet_state / pet_ledger 的 camelCase 字段（下划线列名，
--   由 mapper.rowToApi 转 camelCase 回传，客户端零改写直接 fromMap）。
-- · pet_state 一学生多只（(student_id, pet_id) 主键），v37 多宠物语义不变。
-- · pet_ledger 追加式，id 为客户端生成的确定性主键（幂等 on conflict do nothing）。
-- · 积分不在这里：仍归 point_ledger；这里只有宠物状态与鱼干流水。
-- · 家庭隔离照旧走 RLS（student_id = ANY(app.visible_students)），
--   只给家长/本人的可见集合；跨家庭读写被策略挡住。
-- · 时段字段 daily_quota_date / adopted_at / created_at 都是客户端本地时间串，
--   原样存 TEXT，不做时区换算（与客户端本地规则一致）。
--
-- 本头注口径已于 2026-12-30 搬入 docs/pet-design.md（唯一来源，含日期与核实记录）；
-- 该文件已包含本表全部说明，此处保留原文作历史锚点。

CREATE TABLE IF NOT EXISTS pet_state (
  student_id           TEXT NOT NULL,
  pet_id               TEXT NOT NULL DEFAULT 'cat',
  adopted              INTEGER NOT NULL DEFAULT 0,
  pet_name             TEXT NOT NULL DEFAULT '猫玲薇',
  intimacy             INTEGER NOT NULL DEFAULT 0,
  adopted_at           TEXT NOT NULL DEFAULT '',
  outfit_id            TEXT NOT NULL DEFAULT 'S0',
  owned_outfits        TEXT NOT NULL DEFAULT 'S0',
  unlocked_skill_ids   TEXT NOT NULL DEFAULT '1',
  skill_names_json     TEXT NOT NULL DEFAULT '{}',
  previous_names_json  TEXT NOT NULL DEFAULT '{}',
  last_feed_item       TEXT NOT NULL DEFAULT '',
  consecutive_same_food INTEGER NOT NULL DEFAULT 0,
  last_feed_day        TEXT NOT NULL DEFAULT '',
  last_bonus_day       TEXT NOT NULL DEFAULT '',
  daily_pet_count      INTEGER NOT NULL DEFAULT 0,
  daily_quota_date     TEXT NOT NULL DEFAULT '',
  daily_quota_used     INTEGER NOT NULL DEFAULT 0,
  updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (student_id, pet_id)
);

ALTER TABLE pet_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE pet_state FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS own_rows ON pet_state;
CREATE POLICY own_rows ON pet_state USING (
  student_id = ANY(app_csv_setting('app.visible_students'))
);

CREATE TABLE IF NOT EXISTS pet_ledger (
  id               TEXT PRIMARY KEY,
  student_id       TEXT NOT NULL,
  type             TEXT NOT NULL DEFAULT '',
  wallet           TEXT NOT NULL DEFAULT '',
  amount           INTEGER NOT NULL DEFAULT 0,
  from_wallet      TEXT,
  to_wallet        TEXT,
  rate             INTEGER,
  daily_quota_used INTEGER,
  created_at       TEXT NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_pet_ledger_student
  ON pet_ledger (student_id, created_at);

ALTER TABLE pet_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE pet_ledger FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS own_rows ON pet_ledger;
CREATE POLICY own_rows ON pet_ledger USING (
  student_id = ANY(app_csv_setting('app.visible_students'))
);
