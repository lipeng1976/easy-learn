-- 朗读打卡允许同一天同一素材记多条（2026-11-29）。
--
-- ## 为什么撤掉唯一约束
--
-- 原设计是「同一天同一篇只记一次、只发一次分」，于是孩子重读同一篇时
-- 第二条被数据库直接挡掉。真实使用里的表现是**永远只有第一条记录** ——
-- 界面上的「重新朗读」看起来像没生效，而它其实连一次写入都没发生。
--
-- 现在改成：每读一次都留一条记录；分数仍然按天封顶（服务端算，
-- 见 `src/routes/read-aloud.js` 的 READ_ALOUD_DAILY_CAP）。
--
-- ## 幂等靠主键，不靠业务键
--
-- 客户端为每次录音生成一个 id，重复提交（重试、双击）撞的是同一个主键，
-- 不会变成两条。dedupe_key 保留为普通列：它仍记录「哪个学生哪天哪篇」，
-- 删除记录时用它找到对应的积分流水做冲抵。
--
-- 历史行不需要回填：它们本来就满足新语义。

ALTER TABLE read_aloud_log
  DROP CONSTRAINT IF EXISTS read_aloud_log_student_id_dedupe_key_key;

-- 删记录 / 查当日累计都要按 (student_id, submitted_at) 走，
-- 032 里已有 ix_read_aloud_student_time，这里不再重复建。
