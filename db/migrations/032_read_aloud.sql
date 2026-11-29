-- 朗读打卡记录（2026-11-29）。
--
-- ## 为什么独立一张表，不复用 focus_session
--
-- focus_session 回答的是「今天在某事上花了多久」，它是**时间流水**；
-- 朗读打卡还要回答「读了什么」「有没有录音」「这次发了几分」，而且
-- 同一天同一素材只能发一次分。把那套语义塞进 focus_session，
-- 家长端看到的就只是一串没有素材名和音频的秒数。
--
-- ## 防刷的落点
--
-- 唯一约束 (student_id, dedupe_key) 是最后一道闸：即使客户端漏判，
-- 数据库也不会让同一天同一素材拿到两次积分。
-- dedupe_key 由客户端按 `学生|日期|学科|素材键` 构造（见 read_aloud_model.dart），
-- 服务端只校验它非空、不重新拼 —— 客户端与服务端各拼一次必然漂移。
--
-- ## 多家庭隔离
--
-- 沿用 010 之后的全库口径：student_id + app.visible_students。
-- 空集合必须是空集合，不能因 current_setting 缺失变成「谁都能看」。

CREATE TABLE IF NOT EXISTS read_aloud_log (
  id             TEXT PRIMARY KEY,
  student_id     TEXT NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
  subject        TEXT NOT NULL DEFAULT '英语',
  material_type  TEXT NOT NULL DEFAULT 'self',
  material_id    TEXT NOT NULL DEFAULT '',
  material_title TEXT NOT NULL DEFAULT '自备素材',
  duration_sec   INTEGER NOT NULL DEFAULT 0 CHECK (duration_sec >= 0),
  -- 音频只在客户端本地（第一版）。服务端存空串占位，不存跨设备无效的本地路径。
  audio_path     TEXT NOT NULL DEFAULT '',
  -- 家长设置的「3 分钟档」基础分；与最终发放的 points 分开存，
  -- 否则重算时无法区分「基础分 20」和「已乘过倍数的 20」。
  base_points    INTEGER NOT NULL DEFAULT 5 CHECK (base_points >= 0),
  points         INTEGER NOT NULL DEFAULT 0 CHECK (points >= 0),
  started_at     TIMESTAMPTZ,
  submitted_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  dedupe_key     TEXT NOT NULL,
  UNIQUE (student_id, dedupe_key)
);

CREATE INDEX IF NOT EXISTS ix_read_aloud_student_time
  ON read_aloud_log (student_id, submitted_at DESC);

ALTER TABLE read_aloud_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE read_aloud_log FORCE ROW LEVEL SECURITY;

CREATE POLICY read_aloud_log_own ON read_aloud_log
  USING (student_id = ANY(app_csv_setting('app.visible_students')))
  WITH CHECK (student_id = ANY(app_csv_setting('app.visible_students')));
