-- 花名册性别底色：受控函数只多放行 gender（迁移 043）。
--
-- 老师端花名册要按男/女给表格单元格上浅绿/粉色底色，客户端不能为了拿性别
-- 去 join app_user 整行（那会顺带把手机号等字段暴露给同班同学）。沿用 039
-- 的边界：只有确实在本班的人才能调用；返回值只多一个 gender 文本列。
-- 改成 50 人一屏后，这个字段只决定底色，不参与排序、也不写进班级成员表。
--
-- 返回类型变了，PostgreSQL 不允许 CREATE OR REPLACE 原地改，必须先 DROP。

DROP FUNCTION IF EXISTS classroom_peer_names(text);

CREATE FUNCTION classroom_peer_names(p_classroom_id text)
RETURNS TABLE (id text, name text, student_no text, gender text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
BEGIN
  IF p_classroom_id = ANY(app_csv_setting('app.member_class_ids'))
     OR p_classroom_id = ANY(app_csv_setting('app.owned_class_ids')) THEN
    RETURN QUERY
      SELECT u.id, u.name, m.student_no, coalesce(u.gender, '')
        FROM classroom_member m
        JOIN app_user u ON u.id = m.student_id
       WHERE m.classroom_id = p_classroom_id AND m.status = 'active';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION classroom_peer_names(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classroom_peer_names(text) TO app_rls;
