-- 班级花名册：班级内学号（迁移 039）。
--
-- ## 为什么学号挂在 classroom_member，不挂 app_user
-- 学号是**班级内**的编号：同一个孩子在不同班可以有不同的号，而且只有班主任
-- 需要维护。挂到 app_user 会给所有 22 张表多一个身份字段，还会让「谁有权改
-- 别人的学号」这件事脱离班级边界。这里班主任只能改自己班的那一行。
--
-- ## 为什么扩展受控函数而不是直接 join app_user
-- 原函数刻意只回 id + name，不给同班同学开读整行（含手机号）的口子。
-- 这次只多放行一个班级内学号列，权限边界不变：调用者必须真的在本班。
-- 返回类型变了，PostgreSQL 不允许 CREATE OR REPLACE 原地改，必须先 DROP。

ALTER TABLE classroom_member
  ADD COLUMN IF NOT EXISTS student_no TEXT NOT NULL DEFAULT '';

DROP FUNCTION IF EXISTS classroom_peer_names(text);

CREATE FUNCTION classroom_peer_names(p_classroom_id text)
RETURNS TABLE (id text, name text, student_no text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
BEGIN
  IF p_classroom_id = ANY(app_csv_setting('app.member_class_ids'))
     OR p_classroom_id = ANY(app_csv_setting('app.owned_class_ids')) THEN
    RETURN QUERY
      SELECT u.id, u.name, m.student_no
        FROM classroom_member m
        JOIN app_user u ON u.id = m.student_id
       WHERE m.classroom_id = p_classroom_id AND m.status = 'active';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION classroom_peer_names(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classroom_peer_names(text) TO app_rls;
