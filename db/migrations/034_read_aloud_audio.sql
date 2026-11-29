-- 034 朗读打卡录音的播放类型
--
-- `032_read_aloud.sql` 建 read_aloud_log 时 audio_path 强制写空（第一版音频只存
-- 孩子手机本地）。家长端要听录音之后，字节改存服务端存储（IMAGE_DRIVER=fs/oss），
-- audio_path 存的是服务端键（形如 20261129/<studentId>/<uuid>.m4a）。
--
-- ⚠️ 为什么另存 mime 而不是从键的扩展名反推：
-- 反推要维护一张「扩展名 → MIME」的反查表，而 attachments.js 里的
-- MIME_EXT 是「MIME → 扩展名」的单向表（多个 MIME 映射到同一个扩展名，
-- 例如 audio/mp4 与 audio/x-m4a 都是 .m4a）。反查会静默挑错一个。
-- 播放端拿错 MIME 的症状是「文件下下来了、就是播不出」，很难从症状反推。

alter table read_aloud_log
  add column if not exists audio_mime text not null default '';

comment on column read_aloud_log.audio_path is
  '服务端存储键（20261129/<studentId>/<uuid>.m4a）；空 = 音频只在录入设备本地';
comment on column read_aloud_log.audio_mime is
  '上传时的 MIME（audio/mp4 等）；读取字节时回给播放器';
