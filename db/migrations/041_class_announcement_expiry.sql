-- 班级公告有效期（2026-12-03）：过期后不在学生的班级公共区显示。
--
-- ## 为什么是「一列 + 服务端过滤」而不是定时删除
-- 过期公告要能被老师/学生「查历史」翻出来，所以数据必须留着；
-- 它只是**不再出现在默认列表里**。删行会让「上周老师说过什么」无从查起，
-- 而且定时任务在本机部署里没有可靠的调度器（watchdog 只管进程，不管业务）。
--
-- ## 为什么 NULL = 长期有效
-- 迁移前的两条历史公告没有期限，回填任何一个具体时间都是在替老师做决定；
-- 而回填一个过去的时间会让它们**凭空消失**（正是这次要修的现象的反面）。
-- 因此历史行保持 NULL，语义是「长期」；新发布的公告由服务端强制带上期限，
-- 客户端发布面板必须选 1/3/7/30 天。
ALTER TABLE class_announcement
  ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ;

-- 列表默认按「未过期」筛，索引要能同时服务「按班 + 时间倒序」和这条过滤。
CREATE INDEX IF NOT EXISTS ix_class_announcement_class_expires
  ON class_announcement (classroom_id, expires_at);

COMMENT ON COLUMN class_announcement.expires_at IS
  '有效期截止（含）。NULL = 长期有效（仅迁移前的历史行会为 NULL）。';
