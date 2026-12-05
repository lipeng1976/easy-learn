-- 迁移 042：一条班级作业分享可以带**多份**作业项。
--
-- 背景（2026-12-03）：原来 `class_homework_share` 一行的 `homework_id` 就是全部内容，
-- 学生发布时只能一份一份发；接收方点一次「接受」也只得到一份。
-- 需求改成「发布我的作业默认全选、一次发完；接受方点一次收下全部」。
--
-- 🔴 不删也不改 `class_homework_share.homework_id` 等原有列：
-- 历史分享没有 item 行，读取时回退到那一列，老客户端与旧数据照常工作。
-- 新发布才写 item，item 表是「这一批到底有哪几份」的真相。

CREATE TABLE IF NOT EXISTS class_homework_share_item (
  id                TEXT PRIMARY KEY,
  share_id          TEXT NOT NULL REFERENCES class_homework_share(id) ON DELETE CASCADE,
  -- 来源作业 id：仅追溯用，不 JOIN、不级联（与 share.homework_id 同口径）。
  homework_id       TEXT NOT NULL DEFAULT '',
  -- 发布时的文字快照，与 share 表同名列含义一致。
  title             TEXT NOT NULL DEFAULT '',
  subject           TEXT NOT NULL DEFAULT '',
  due_at            TIMESTAMPTZ,
  estimated_minutes INTEGER,
  summary           TEXT NOT NULL DEFAULT '',
  sort_order        INTEGER NOT NULL DEFAULT 0,
  UNIQUE (share_id, homework_id)
);

CREATE INDEX IF NOT EXISTS ix_class_homework_share_item_share
  ON class_homework_share_item (share_id, sort_order);

-- app_rls 的授权由 002_rls.sql 的 ALTER DEFAULT PRIVILEGES 负责；
-- app_auth 不在白名单里（assertAuthRoleScoped 会逐表断言它没有权限）。

ALTER TABLE class_homework_share_item ENABLE ROW LEVEL SECURITY;
ALTER TABLE class_homework_share_item FORCE ROW LEVEL SECURITY;

-- 读：凡是能读到那条分享的人，就能读它的作业项（发布者、同班同学、班主任）。
-- 写：只有发布者本人能往自己的分享下加项 —— 接收方永远不写这张表。
CREATE POLICY class_homework_share_item_visible ON class_homework_share_item
  USING (
    share_id IN (
      SELECT id FROM class_homework_share
       WHERE sender_id = ANY(app_csv_setting('app.visible_students'))
          OR classroom_id = ANY(app_csv_setting('app.member_class_ids'))
          OR classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
    )
  )
  WITH CHECK (
    share_id IN (
      SELECT id FROM class_homework_share
       WHERE sender_id = current_setting('app.user_id', true)
    )
  );
