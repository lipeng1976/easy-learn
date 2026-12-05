-- 班级公告（2026-12-02）：班主任向本班学生发布文字通知。
--
-- ## 为什么只有班主任能发
-- 任课老师能看进度、能管自己科目，但"面向全班的正式通知"只有一个出口，
-- 否则学生对着两条互相矛盾的公告不知道听谁的。班主任转让后，发公告的
-- 权力跟着 owner_user_id 走，不需要改任何一张表。
--
-- ## 为什么 SELECT 用 member/owned 两个 GUC
-- 学生的 active 成员关系、老师的 active 任课关系都在 app.member_class_ids
-- （见 db.js resolveClassroomScopes），班主任的班在 app.owned_class_ids。
-- 老师**绝不进 app.visible_students**，所以这里不会顺带打开其他 22 张表。
--
-- ## 为什么拆成三条 policy
-- 一条 policy 的 USING 同时管 SELECT/UPDATE/DELETE：若只为读而放行整班，
-- 学生就能删班主任的公告。拆开后 DELETE 只认 author_id，学生无删除口子。
CREATE TABLE IF NOT EXISTS class_announcement (
  id           TEXT PRIMARY KEY,
  classroom_id TEXT NOT NULL REFERENCES classroom(id) ON DELETE CASCADE,
  author_id    TEXT NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
  author_name  TEXT NOT NULL,
  content      TEXT NOT NULL CHECK (char_length(btrim(content)) BETWEEN 1 AND 500),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_class_announcement_class
  ON class_announcement (classroom_id, created_at DESC);

ALTER TABLE class_announcement ENABLE ROW LEVEL SECURITY;
ALTER TABLE class_announcement FORCE ROW LEVEL SECURITY;

CREATE POLICY class_announcement_read ON class_announcement
  FOR SELECT USING (
    classroom_id = ANY(app_csv_setting('app.member_class_ids'))
    OR classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
  );

CREATE POLICY class_announcement_insert ON class_announcement
  FOR INSERT WITH CHECK (
    classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
    AND author_id = current_setting('app.user_id', true)
  );

CREATE POLICY class_announcement_delete ON class_announcement
  FOR DELETE USING (author_id = current_setting('app.user_id', true));
