-- 朗读素材（2026-11-29）。
--
-- ## 为什么不复用 reading_book
--
-- reading_book → reading_task → reading_log 是「布置一本书、读到第几课」的
-- 长期任务语义。朗读打卡只需要「有哪些可朗读的短文 / 课文」，读一次留一条
-- read_aloud_log。把两件事塞进一张表，会出现「朗读了却没推进 reading_task」
-- 这种谁都解释不清的状态。所以素材独立成轻量表，英语 / 语文共用。
--
-- ## subject 用规范词
--
-- 与客户端 kSubjectNames 同一套（英语 / 语文），不许存 en / chinese / 英文。
-- 一个语义只许一个词。

CREATE TABLE IF NOT EXISTS read_aloud_material (
  id          TEXT PRIMARY KEY,
  student_id  TEXT NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
  subject     TEXT NOT NULL,
  title       TEXT NOT NULL,
  -- ima / manual
  source      TEXT NOT NULL DEFAULT 'ima',
  source_media_id TEXT NOT NULL DEFAULT '',
  source_path TEXT NOT NULL DEFAULT '',
  -- 一个 md 里的每一课是一行；整篇没有分课标题时是第 1 课。
  lesson_no   INTEGER NOT NULL DEFAULT 1,
  body        TEXT NOT NULL DEFAULT '',
  char_count  INTEGER NOT NULL DEFAULT 0,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (student_id, source_media_id, lesson_no)
);

CREATE INDEX IF NOT EXISTS ix_read_aloud_material_student
  ON read_aloud_material (student_id, subject, lesson_no);

ALTER TABLE read_aloud_material ENABLE ROW LEVEL SECURITY;
ALTER TABLE read_aloud_material FORCE ROW LEVEL SECURITY;

CREATE POLICY read_aloud_material_own ON read_aloud_material
  USING (student_id = ANY(app_csv_setting('app.visible_students')))
  WITH CHECK (student_id = ANY(app_csv_setting('app.visible_students')));
