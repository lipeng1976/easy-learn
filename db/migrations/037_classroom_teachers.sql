-- 班级增强：8 位班级号、任课老师入班、当天作业完成情况（2026-12-02）。
--
-- 承接 036，本轮按用户确认的四个口径：
--   ① 班级号 8 位 = 2 位学校简称 + 6 位班号（只含大写字母与数字），建班时由班主任填；
--   ② 创建班级的人就是**班主任**；其他任课老师凭班级号申请，班主任确认后才进班；
--   ③ 老师账号有且只有一门科目（app_user.subject），服务端据此过滤作业，客户端改不了；
--   ④ 老师可加入多个班，进度查询必须指定班级；班主任看全科，任课老师只看自己科目。
--
-- ## 为什么"班主任"不单独建一张角色表
--
-- 班主任 = `classroom.owner_user_id`，**只有一个真相**。转让就是一次 UPDATE；
-- 若另建 `is_head` 布尔，两处会不同步，而症状是"转完了还看得见全班"。
-- 原班主任转让后仍是本班 active 任课老师（classroom_teacher 里那一行不动）。
--
-- ## 为什么进度查询走 SECURITY DEFINER 函数
--
-- 老师的 visible_students 刻意为空（036 文件头）：一旦并入全班学生，现有 22 张表
-- 的 RLS 会立刻把作业、错题、照片、积分全打开。这里改成"只把一张按班级+科目+日期
-- 剪过的视图交出去"：函数内部校验调用者确实在该班，返回列里没有手机号、没有照片。
-- 少一道校验就是"输入任意班级 id 拿到全校作业"的越权面。
--
-- ## 为什么老师班级关系不进 app.visible_students
--
-- 仍然只进 `app.member_class_ids`（见 db.js resolveClassroomScopes），
-- 让 036 的四张班级表认得老师，但绝不扩大到其他业务表。

-- ===== 1. 老师科目（账号级，一个账号只教一科）=====
ALTER TABLE app_user ADD COLUMN IF NOT EXISTS subject TEXT NOT NULL DEFAULT '';

-- ===== 2. 班级教师关系 =====
CREATE TABLE IF NOT EXISTS classroom_teacher (
  id           TEXT PRIMARY KEY,
  classroom_id TEXT NOT NULL REFERENCES classroom(id) ON DELETE CASCADE,
  teacher_id   TEXT NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
  -- 申请即 pending；班主任确认才 active；拒绝/移出写 removed。
  -- 与 classroom_member 的"申请即加入"不同：老师的申请必须有人点头。
  status       TEXT NOT NULL DEFAULT 'pending'
                 CHECK (status IN ('pending', 'active', 'removed')),
  -- 谁发起的：老师本人。保留它与 relationship / classroom_member 同构。
  sender_id    TEXT NOT NULL,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  decided_at   TIMESTAMPTZ,
  UNIQUE (classroom_id, teacher_id)
);

CREATE INDEX IF NOT EXISTS ix_classroom_teacher_teacher
  ON classroom_teacher (teacher_id, status, classroom_id);
CREATE INDEX IF NOT EXISTS ix_classroom_teacher_class
  ON classroom_teacher (classroom_id, status);

-- 进度查询要按"接受后生成的作业 id"标出来源班级；补一条索引免得每条作业扫一次。
CREATE INDEX IF NOT EXISTS ix_class_homework_receipt_homework
  ON class_homework_receipt (homework_id)
  WHERE status = 'accepted';

-- ===== 3. 受控函数：班级教师名单 =====
--
-- app_user 的 policy 不放行"同班老师"，连手机号一起读出来是越权。
-- 函数只回 id + name + subject，且内部校验：
--   · 班主任：pending / active / removed 都能看；
--   · 普通任课老师：只能看 active 的同事；pending 申请只有班主任能处理。
CREATE OR REPLACE FUNCTION classroom_teacher_people(
  p_classroom_id text, p_status text
)
RETURNS TABLE (id text, name text, subject text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me    text := current_setting('app.user_id', true);
  v_owner text;
  v_role  text;
BEGIN
  IF v_me IS NULL OR v_me = '' OR p_status NOT IN ('pending', 'active', 'removed') THEN
    RETURN;
  END IF;
  SELECT u.role, c.owner_user_id INTO v_role, v_owner
    FROM app_user u
    LEFT JOIN classroom c ON c.id = p_classroom_id
   WHERE u.id = v_me;
  IF v_role IS DISTINCT FROM 'teacher' OR v_owner IS NULL THEN RETURN; END IF;
  IF v_owner <> v_me AND p_status <> 'active' THEN RETURN; END IF;
  IF v_owner <> v_me AND NOT EXISTS (
      SELECT 1 FROM classroom_teacher t
       WHERE t.classroom_id = p_classroom_id
         AND t.teacher_id = v_me AND t.status = 'active'
  ) THEN RETURN; END IF;

  RETURN QUERY
    SELECT u.id, u.name, u.subject
      FROM classroom_teacher t
      JOIN app_user u ON u.id = t.teacher_id
     WHERE t.classroom_id = p_classroom_id AND t.status = p_status
     ORDER BY u.name, u.id;
END;
$$;

REVOKE ALL ON FUNCTION classroom_teacher_people(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classroom_teacher_people(text, text) TO app_rls;

-- ===== 4. 受控函数：转让班主任 =====
--
-- 两道校验都在数据库里：端点漏判也不能把班主任转给班外人。
-- 原班主任的 classroom_teacher 行不动 —— 转让后他自然成为任课老师。
CREATE OR REPLACE FUNCTION classroom_transfer_head(
  p_classroom_id text, p_teacher_id text
)
RETURNS TABLE (
  id text, name text, code text, owner_user_id text, created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
-- RETURNS TABLE 的输出列名（id/name/code/owner_user_id）与表列名同名。
-- 不声明优先级的话 UPDATE ... WHERE id = ... 会 42702 ambiguous（不报错也会静默写错行）。
#variable_conflict use_column
DECLARE
  v_me    text := current_setting('app.user_id', true);
  v_owner text;
BEGIN
  SELECT c.owner_user_id INTO v_owner FROM classroom c WHERE c.id = p_classroom_id;
  IF v_owner IS NULL OR v_owner <> v_me THEN
    RAISE EXCEPTION '只有班主任可以转让班主任角色' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
      SELECT 1 FROM classroom_teacher t
       WHERE t.classroom_id = p_classroom_id
         AND t.teacher_id = p_teacher_id AND t.status = 'active'
  ) THEN
    RAISE EXCEPTION '目标老师不在本班' USING ERRCODE = '22023';
  END IF;
  -- 原班主任此前不是 classroom_teacher 行（他的身份来自 owner_user_id）。
  -- 转让的那一刻必须给他补一行 active，否则他立刻失去本班访问权——
  -- 症状是"转完了王老师自己什么都看不见"，而且不报错。
  INSERT INTO classroom_teacher (id, classroom_id, teacher_id, status, sender_id, decided_at)
  VALUES ('ct_' || md5(random()::text || clock_timestamp()::text),
          p_classroom_id, v_owner, 'active', v_owner, now())
  ON CONFLICT (classroom_id, teacher_id) DO NOTHING;
  UPDATE classroom SET owner_user_id = p_teacher_id WHERE id = p_classroom_id;
  -- 回读必须在函数里做：withRequestContext 的 member_class_ids 是事务开始
  -- 时的快照，转让后旧班主任还没"在班里"的记录，端点自己 SELECT 会被
  -- RLS 静默挡成 0 行（接口 200，data.classroom = null）。
  RETURN QUERY
    SELECT c.id, c.name, c.code, c.owner_user_id, c.created_at
      FROM classroom c WHERE c.id = p_classroom_id;
END;
$$;

REVOKE ALL ON FUNCTION classroom_transfer_head(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classroom_transfer_head(text, text) TO app_rls;

-- ===== 5. 受控函数：当天作业完成情况 =====
--
-- 只回作业文字状态，不回照片、不回手机号、不回其它班级的作业。
-- 日期按 Asia/Shanghai 切：作业 due_at 的"当天"是用户墙上的当天（与 calendar.js 同口径）。
-- 任课老师的科目从 app_user.subject 现读；客户端传的 subject 只是显示用，不参与过滤。
CREATE OR REPLACE FUNCTION classroom_homework_progress(
  p_classroom_id text, p_day date
)
RETURNS TABLE (
  student_id    text,
  student_name  text,
  homework_id   text,
  title         text,
  subject       text,
  status        text,
  due_at        timestamptz,
  submitted_at  timestamptz,
  score         integer,
  from_class    boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me       text := current_setting('app.user_id', true);
  v_owner    text;
  v_role     text;
  v_subject  text;
BEGIN
  IF v_me IS NULL OR v_me = '' OR p_day IS NULL THEN RETURN; END IF;
  SELECT u.role, u.subject, c.owner_user_id INTO v_role, v_subject, v_owner
    FROM app_user u
    LEFT JOIN classroom c ON c.id = p_classroom_id
   WHERE u.id = v_me;
  IF v_role IS DISTINCT FROM 'teacher' OR v_owner IS NULL THEN RETURN; END IF;
  IF v_owner <> v_me AND NOT EXISTS (
      SELECT 1 FROM classroom_teacher t
       WHERE t.classroom_id = p_classroom_id
         AND t.teacher_id = v_me AND t.status = 'active'
  ) THEN RETURN; END IF;

  RETURN QUERY
    SELECT u.id, u.name, h.id, coalesce(h.title, ''), coalesce(h.subject, ''),
           coalesce(h.status, ''), h.due_at, h.submitted_at, h.score,
           EXISTS (
             SELECT 1 FROM class_homework_receipt r
              WHERE r.homework_id = h.id AND r.status = 'accepted'
           ) AS from_class
      FROM classroom_member m
      JOIN app_user u ON u.id = m.student_id
      JOIN homework h ON h.student_id = m.student_id
     WHERE m.classroom_id = p_classroom_id
       AND m.status = 'active'
       AND h.due_at IS NOT NULL
       AND (h.due_at AT TIME ZONE 'Asia/Shanghai')::date = p_day
       AND (v_owner = v_me OR coalesce(h.subject, '') = v_subject)
     ORDER BY u.name, h.due_at, h.id;
END;
$$;

REVOKE ALL ON FUNCTION classroom_homework_progress(text, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classroom_homework_progress(text, date) TO app_rls;

-- ===== 6. RLS =====
-- 002_rls.sql 的 ALTER DEFAULT PRIVILEGES 已经把新表授权给 app_rls；
-- app_auth 不在白名单，assertAuthRoleScoped 会逐表断言它对这些表没有权限。
ALTER TABLE classroom_teacher ENABLE ROW LEVEL SECURITY;
ALTER TABLE classroom_teacher FORCE ROW LEVEL SECURITY;
CREATE POLICY classroom_teacher_visible ON classroom_teacher
  USING (
    teacher_id = current_setting('app.user_id', true)
    OR classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
    -- 申请时服务端查到班级后设的精确 id；平时为空串，匹配不到任何行。
    OR classroom_id = current_setting('app.apply_class_id', true)
  )
  WITH CHECK (
    teacher_id = current_setting('app.user_id', true)
    OR classroom_id = ANY(app_csv_setting('app.owned_class_ids'))
    OR classroom_id = current_setting('app.apply_class_id', true)
  );
