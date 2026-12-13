-- 英文阅读打卡：时长门槛与积分（2026-12-12）。
--
-- ## 为什么把两列加在 reading_log 上，而不是另开一张「阅读积分表」
--
-- 「一次阅读」的真相本来就是 reading_log 里的一行：哪天、哪个任务、第几课、
-- 一篇只算一次（uq_reading_log_lesson 唯一约束）。积分是这一行的**结果**，
-- 不是另一件可以独立发生的事。另开表就要再定一次幂等键，还会出现
-- 「进度有、分没有」或反过来这种查不出原因的状态。
--
-- ## 积分口径
--
-- 客户端在阅读页计时（切后台/切课不计），打卡把 duration_sec 一起送上来；
-- 服务端只在 duration_sec >= 300（5 分钟）时按家长配置的基础分发分，
-- 否则 points=0，但记录照存 —— 与朗读打卡「未达阶梯留记录、不倒扣」同款。
-- 真正入账仍走 point_ledger：这里回传 points 与 log_id，客户端拿
-- `reading:<log_id>` 作防重键调 /data/points/earn，重试不会重复记账。
--
-- ⚠️ 时长由客户端上报、服务端只做门槛判定与分值复算（与朗读录音同一口径）。
--   要防的是「随手点一下就领分」，不是对抗性伪造；真要服务端计时得另加
--   签发 started_at 的端点，属于下一阶段的事。
--
-- ## 兼容
--
-- 两列都有 DEFAULT 0：迁移前的历史打卡行自动是「0 秒 / 0 分」，
-- 不补发历史分（历史数据永久保留，不批量回填）。

ALTER TABLE reading_log
  ADD COLUMN IF NOT EXISTS duration_sec INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS points       INTEGER NOT NULL DEFAULT 0;
