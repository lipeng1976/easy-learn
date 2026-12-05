-- 班级入班认证开关（迁移 040）。
--
-- ## 默认 false，不是 true
-- 036 上线时学生「申请即加入」，所有存量班级与用户心智都是这个行为。
-- 默认 true 会让老班在学生无感知的情况下突然需要班主任审批，孩子点了
-- 「申请加入」却没进班，看起来就是功能坏了。开关由班主任在自己班里主动打开。
--
-- ## pending 不是新增的状态词
-- 036 的 classroom_member.status 已经预留 'pending' 和 'removed'，
-- 当初注释就写了「将来改成老师审批，只改插入那一处」。这里兑现那句话：
-- applyToClassroom 按 require_approval 决定插入 active 还是 pending；
-- 花名册 classroom_peer_names() 与 037 的作业进度函数都只认 active，
-- 待审学生不会提前看到班级作业，也不会提前出现在花名册里。
-- 关闭认证时把该班 pending 行一并转 active，否则学生得再点一次申请才进得去。
--
-- ## 为什么待审名单也要走 SECURITY DEFINER
-- 班主任读不到非 visible 学生的 app_user 整行（老师 visible_students 恒空，
-- 这是权限边界，不能为了一个名单破例）。受控函数只交出成员 id / 学生 id /
-- 姓名 / 申请时间，且调用者必须是该班 owner，手机号等字段一概不放行。

ALTER TABLE classroom
  ADD COLUMN IF NOT EXISTS require_approval BOOLEAN NOT NULL DEFAULT false;

COMMENT ON COLUMN classroom.require_approval IS
  '入班是否需要班主任确认；默认 false，保持申请即加入的老行为';

CREATE OR REPLACE FUNCTION classroom_pending_students(p_classroom_id text)
RETURNS TABLE (member_id text, student_id text, name text, requested_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
BEGIN
  IF p_classroom_id = ANY(app_csv_setting('app.owned_class_ids')) THEN
    RETURN QUERY
      SELECT m.id, u.id, u.name, m.created_at
        FROM classroom_member m
        JOIN app_user u ON u.id = m.student_id
       WHERE m.classroom_id = p_classroom_id AND m.status = 'pending'
       ORDER BY m.created_at, m.id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION classroom_pending_students(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classroom_pending_students(text) TO app_rls;
