-- 047 萌宠技能视频上服务端（不再打进 APK）
--
-- ## 为什么现在要上服务端
--
-- 9 个技能视频（合计约 30MB）原先躺在 frontend/assets/skills/ 里，
-- 被 pubspec 的 assets 段整个打进包：
--
--   · 包体积被视频吃掉，而这 9 段视频只有「已解锁该特技并点播放」时才用得上；
--   · 换一段素材就要重新出包（用户明确要求：素材更新不该等于重新打包）；
--   · 用户 2026-12-26 定：「不要打包到 pkg 包里，只有解锁了特技才首次去加载，
--     缓存的本机，如果本机没缓存，那就再次从服务端下载播放」。
--
-- ## 口径
--
-- · 这张表是**部署级共享内容**：一技能一行，所有家庭读同一份字节。
--   所以主键就是 skill_id，**没有 student_id 列** —— 按学生复制 9 行纯浪费。
-- · 因此这张表**不开 RLS**。可见性由路由层收口：
--   requireVisibleStudent(ctx.visibleStudents, query.studentId) 越界 403，
--   再按 skill_id 取行。与 pet_state 的「RLS + 可见集合」双保险不同，
--   这里内容与学生无关，只有一道闸，是刻意的。
-- · storage_key 走既有 imageStore 的键格式（<YYYYMMDD>/pet_skills/<uuid>.mp4）：
--   SERVER_KEY_PATTERN 只认三段，上传时 studentId 传 'pet_skills'，
--   经 safeSegment 原样保留（只有含斜杠的多段路径才会被压平）。
-- · 上传走 PUT raw 字节 + store.put；读取有两条：
--   - GET /data/pet/skill-video/sign  对象存储签名直读（视频流式播放、不落内存）
--   - GET /data/pet/skill-video/file  raw 字节回落（fs 后端 / 不支持直读时）
-- · 客户端拿到字节后缓存在应用支持目录，命中就不再发请求（LRU 上限）。
--
-- ## 判据在哪
--
-- backend/data-service/test/pet.test.js：清单口径、签名直读不可用时的三种
-- 失败 reason、raw 字节与上传字节逐字节相同、越界 studentId 403。
--
-- 本头注口径已于 2026-12-30 搬入 docs/pet-design.md（唯一来源）；
-- ⚠️ 头注写「9 个视频」是落地当时数字，现清单 11 条（双端对齐判据见 pet.test.js）。

CREATE TABLE IF NOT EXISTS pet_skill_video (
  skill_id    INTEGER PRIMARY KEY,
  storage_key TEXT NOT NULL,
  mime_type   TEXT NOT NULL DEFAULT 'video/mp4',
  file_name   TEXT NOT NULL DEFAULT '',
  byte_size   INTEGER NOT NULL DEFAULT 0,
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE pet_skill_video IS
  '萌宠技能视频（部署级共享内容，一技能一行；不开 RLS，可见性由路由层按 studentId 收口）';
