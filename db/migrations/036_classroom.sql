-- 教师班级与班级作业分享（2026-12-02）。
--
-- 设计来源：`docs/cloud-migration-plan.md` §10.5–10.6（老师角色 + 入班流程）。
-- 这次按用户确认的口径落地四件事：
--   ① 老师可自助注册并建班，班级号由建班时生成；
--   ② 学生凭班级号申请，**申请即加入**（status 显式写 active）；
--   ③ 学生把当天作业项发布到班级，生成一条"分享 + 每个同学的回执"；
--   ④ 同学接受 → 复制文字信息生成自己的新作业；忽略 → 只改回执状态。
--
-- ## 为什么 vis 里没有老师的学生（与 §10.6 ③ 的一处有意收窄）
--
-- §10.6 预留了"visible_students 的第三个来源 = 老师班上的学生"，但那是为
-- 「老师看全班作业」准备的。本次教师端只做建班与成员列表，**不做看作业/分数/错题**
-- （文档 §10.5 明确把后两层列为高隐私、需另行确认）。若这里把全班学生塞进
-- app.visible_students，现有 22 张表的 policy 会**立刻**把全班作业、错题、照片、
-- 积分全部对老师打开——一个界面上不存在的越权面。
--
-- 所以老师的班级成员单独放在 `app.owned_class_ids` 这个 GUC 里，只供本迁移的
-- 四张表的 policy 使用，不进 app.visible_students。将来真要开放"老师看全班"，
-- 那是一次明确的决定（并要回答 gradedAt 归属），不是这里顺手打开的结果。
--
-- ## 为什么没有在 policy 里 join classroom_member
--
-- classroom 的 policy 若查 classroom_member，而 classroom_member 的 policy 又查
-- classroom，PG 会报 `infinite recursion detected in policy for relation`。
-- 因此班级归属集合由 `withRequestContext` 在事务里算好，以两个 GUC 传进来：
--   app.member_class_ids —— 我（或我的 visible 学生）active 所在班；
--   app.owned_class_ids   —— 我是 owner 的班（目前只有老师有）。
-- 两个集合都是服务端算出来的，客户端无从设置。
--
-- ## 为什么申请要 set_config('app.class_code', ...)
--
-- 学生手里的只有班级号。`classroom` 不能对所有人 USING(true)（那等于能列全班），
-- 于是 apply 端点在事务里把待查的 code 设进 GUC，policy 只放行这一个精确值。
-- 客户端无法直接设置 GUC；它能做的只是调用端点传 code，而端点只回"找到/没找到"。

CREATE TABLE IF NOT EXISTS classroom (
  id            TEXT PRIMARY KEY,
  name          TEXT NOT NULL,
  -- 班级号，建班时由服务端生成；学生凭它申请加入。
  code          TEXT NOT NULL UNIQUE,
  -- 级联是给账号清理用的：测试与运维删 app_user 时不能撞外键；
  -- 班级本身跟着 owner 一起消失是合理的（没有老师的班没有服务对象）。
  owner_user_id TEXT NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS classroom_member (
  id           TEXT PRIMARY KEY,
  classroom_id TEXT NOT NULL REFERENCES classroom(id) ON DELETE CASCADE,
  student_id   TEXT NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
  -- 谁发起的申请。当前只有学生自己，留着与 relationship 同构。
  sender_id    TEXT NOT NULL,
  -- 申请即加入 ⇒ 插入时显式写 'active'。
  -- 将来改成老师审批，只改插入那一处；老成员仍是 active，不需要数据迁移。
  status       TEXT NOT NULL DEFAULT 'active'
                 CHECK (status IN ('active', 'pending', 'removed')),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (classroom_id, student_id)
);

CREATE INDEX IF NOT EXISTS ix_classroom_member_student
  ON classroom_member (student_id, status, classroom_id);
CREATE INDEX IF NOT EXISTS ix_classroom_member_class
  ON classroom_member (classroom_id, status);

/**
 * 班级作业分享。
 *
 * 存**文字快照**，不引用 homework 行：原作业可能被学生删掉（deleteHomework 会
 * 连带删照片与错题），而已经发出去的分享不能因此消失。
 * 照片按用户确认的口径**不复制**——接受方得到的是一条只有文字的新作业。
 */
CREATE TABLE IF NOT EXISTS class_homework_share (
  id               TEXT PRIMARY KEY,
  classroom_id     TEXT NOT NULL REFERENCES classroom(id) ON DELETE CASCADE,
  sender_id        TEXT NOT NULL,
  -- 发布时的名字快照：app_user 的 policy 只放行自己 / visible 学生 / 结伴对端，
  -- 同班同学的名字在普通查询里读不到。存快照比为此放开整张用户表安全得多。
  sender_name      TEXT NOT NULL DEFAULT '',
  -- 来源作业 id，仅用于"这条是从哪份发的"追溯；不 JOIN、不级联。
  homework_id      TEXT NOT NULL DEFAULT '',
  title            TEXT NOT NULL DEFAULT '',
  subject          TEXT NOT NULL DEFAULT '',
  due_at           TIMESTAMPTZ,
  estimated_minutes INTEGER,
  summary          TEXT NOT NULL DEFAULT '',
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  -- 同一份作业重复点"发布"不产生第二条（也就不会给全班重复发通知）。
  UNIQUE (classroom_id, sender_id, homework_id)
);

CREATE INDEX IF NOT EXISTS ix_class_homework_share_class
  ON class_homework_share (classroom_id, created_at DESC);

/**
 * 每个同学对每条分享的处理结果。
 *
 * 发布时给班里每个 active 成员（除发布者）插一条 pending；接受/忽略只改状态。
 * 唯一约束 (share_id, student_id) 同时是幂等键：重复发布/重复点击不会造第二条。
 */
CREATE TABLE IF NOT EXISTS class_homework_receipt (
  id          TEXT PRIMARY KEY,
  share_id    TEXT NOT NULL REFERENCES class_homework_share(id) ON DELETE CASCADE,
  student_id  TEXT NOT NULL,
  status      TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'ignored')),
  decided_at  TIMESTAMPTZ,
  -- 接受时新建的作业 id。忽略时保持空串。
  homework_id TEXT NOT NULL DEFAULT '',
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (share_id, student_id)
);

CREATE INDEX IF NOT EXISTS ix_class_homework_receipt_student
  ON class_homework_receipt (student_id, status, created_at DESC);

-- ===== 班级成员姓名 =====
--
-- app_user 的 policy 刻意不放行"同班同学"：那会连手机号一起读出来。
-- 这里用一个只返回 id + name 的 SECURITY DEFINER 函数，两次收口：
--   ① 只 GRANT 给 app_rls（PUBLIC 全部撤销）；
--   ② 函数内部先校验调用者确实在该班（owner 或 active 成员）。
-- 少任何一道，都是"输入任意班级 id 拿到全库姓名"的越权面。
CREATE OR REPLACE FUNCTION classroom_peer_names(p_classroom_id text)
RETURNS TABLE (id text, name text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_classroom_id = ANY(app_csv_setting('app.member_class_ids'))
     OR p_classroom_id = ANY(app_csv_setting('app.owned_class_ids')) THEN
    RETURN QUERY
      SELECT u.id, u.name
        FROM classroom_member m
        JOIN app_user u ON u.id = m.student_id
       WHERE m.classroom_id = p_classroom_id AND m.status = 'active';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION classroom_peer_names(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classroom_peer_names(text) TO app_rls;

-- ===== RLS =====
-- 002_rls.sql 的 ALTER DEFAULT PRIVILEGES 已经把新表授权给 app_rls；
-- app_auth 不在白名单里，assertAuthRoleScoped 会逐表断言它对这些表没有权限。

ALTER TABLE classroom ENABLE ROW LEVEL SECURITY;
ALTER TABLE classroom FORCE ROW LEVEL SECURITY;
CREATE POLICY classroom_visible ON classroom
  USING (
    owner_user_id = current_setting('app.user_id', true)
    OR id = ANY(app_csv_setting('app.member_class_ids'))
    OR code = current_setting('app.class_code', true)
  )
  WITH CHECK (owner_user_id = current_setting('app.user_id', true));

ALTER TABLE classroom_member ENABLE ROW LEVEL SECURITY;
ALTER TABLE classroom_member FORCE ROW LEVEL SECURITY;
CREATE POLICY classroom_member_visible ON classroom_member
  USING (
    student_id = ANY(app_csv_setting('app.visible_students'))
    OR classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
    OR sender_id = current_setting('app.user_id', true)
    -- 发布动作要给同班同学插回执，必须先能列出他们。只在 publish 端点里
    -- 设置这个 GUC，平时学生之间不能互查成员行（名字另走受控函数）。
    OR classroom_id = current_setting('app.publish_class_id', true)
  )
  WITH CHECK (
    student_id = ANY(app_csv_setting('app.visible_students'))
    OR classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
    OR sender_id = current_setting('app.user_id', true)
    OR classroom_id = current_setting('app.publish_class_id', true)
  );

ALTER TABLE class_homework_share ENABLE ROW LEVEL SECURITY;
ALTER TABLE class_homework_share FORCE ROW LEVEL SECURITY;
CREATE POLICY class_homework_share_visible ON class_homework_share
  USING (
    sender_id = ANY(app_csv_setting('app.visible_students'))
    OR classroom_id = ANY(app_csv_setting('app.member_class_ids'))
    OR classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
  )
  WITH CHECK (
    sender_id = ANY(app_csv_setting('app.visible_students'))
    AND classroom_id = ANY(app_csv_setting('app.member_class_ids'))
  );

ALTER TABLE class_homework_receipt ENABLE ROW LEVEL SECURITY;
ALTER TABLE class_homework_receipt FORCE ROW LEVEL SECURITY;
-- 第二段让**发布者**能给自己发出的分享插回执（回执的 student_id 是别的同学，
-- 不在发布者的 visible_students 里）。少了它，发布会在 INSERT 时被 RLS 静默挡掉。
CREATE POLICY class_homework_receipt_visible ON class_homework_receipt
  USING (
    student_id = ANY(app_csv_setting('app.visible_students'))
    OR share_id IN (
      SELECT id FROM class_homework_share
       WHERE sender_id = ANY(app_csv_setting('app.visible_students'))
    )
  )
  WITH CHECK (
    student_id = ANY(app_csv_setting('app.visible_students'))
    OR share_id IN (
      SELECT id FROM class_homework_share
       WHERE sender_id = ANY(app_csv_setting('app.visible_students'))
    )
  );
