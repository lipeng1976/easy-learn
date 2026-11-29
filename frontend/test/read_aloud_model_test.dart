import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/read_aloud_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 朗读打卡模型的判据。
///
/// 阶梯与防刷键都是「写错了也不报错、只是分不对」的东西，
/// 所以必须逐条钉住，并且带差一秒 / 换一天的反面。
void main() {
  group('朗读积分阶梯', () {
    test('未到 3 分钟不发分', () {
      expect(readAloudPoints(0, 5), 0);
      expect(readAloudPoints(179, 5), 0);
    });

    test('取达到的最高一档，不累加', () {
      expect(readAloudPoints(180, 5), 5);
      expect(readAloudPoints(299, 5), 5);
      expect(readAloudPoints(300, 5), 10);
      expect(readAloudPoints(599, 5), 10);
      expect(readAloudPoints(600, 5), 20);
      expect(readAloudPoints(3600, 5), 20);
    });

    test('基础分来自家长设置，不是写死 5', () {
      expect(readAloudPoints(180, 8), 8);
      expect(readAloudPoints(600, 8), 32);
    });
  });

  group('防刷键', () {
    final day = DateTime(2026, 11, 29, 9, 30);

    test('同学生同天同素材 = 同一个键', () {
      final a = ReadAloudLog.buildDedupeKey(
        studentId: 's1', submittedAt: day, subject: '英语', materialId: 'm1');
      final b = ReadAloudLog.buildDedupeKey(
        studentId: 's1',
        submittedAt: DateTime(2026, 11, 29, 20, 0),
        subject: '英语',
        materialId: 'm1');
      expect(a, b);
    });

    test('换一天 / 换素材 / 换学科 / 换学生都能重发', () {
      final base = ReadAloudLog.buildDedupeKey(
        studentId: 's1', submittedAt: day, subject: '英语', materialId: 'm1');
      expect(
        ReadAloudLog.buildDedupeKey(
          studentId: 's1',
          submittedAt: day.add(const Duration(days: 1)),
          subject: '英语',
          materialId: 'm1'),
        isNot(base),
      );
      expect(
        ReadAloudLog.buildDedupeKey(
          studentId: 's1', submittedAt: day, subject: '英语', materialId: 'm2'),
        isNot(base),
      );
      expect(
        ReadAloudLog.buildDedupeKey(
          studentId: 's1', submittedAt: day, subject: '语文', materialId: 'm1'),
        isNot(base),
      );
      expect(
        ReadAloudLog.buildDedupeKey(
          studentId: 's2', submittedAt: day, subject: '英语', materialId: 'm1'),
        isNot(base),
      );
    });

    test('自读没有素材 id 时按 self 归一，每天只一次', () {
      final a = ReadAloudLog.buildDedupeKey(
        studentId: 's1', submittedAt: day, subject: '语文', materialId: '');
      expect(a.endsWith('|self'), isTrue);
      expect(
        ReadAloudLog.buildDedupeKey(
          studentId: 's1', submittedAt: day, subject: '语文', materialId: ''),
        a,
      );
    });
  });

  test('basePoints 与 points 分开存，round-trip 不串', () {
    final log = ReadAloudLog(
      id: 'ra_1',
      studentId: 's1',
      subject: '英语',
      durationSec: 600,
      startedAt: '2026-11-29T09:00:00',
      submittedAt: '2026-11-29T09:10:00',
      basePoints: 5,
      points: 20,
    );
    final restored = ReadAloudLog.fromMap(log.toMap());
    expect(restored.basePoints, 5);
    expect(restored.points, 20);
    expect(restored.durationLabel, '10分00秒');
  });

  group('录音的两份位置（本地与云端）', () {
    test('服务端的 audioPath 装的是存储键 → 读进 remoteKey，本地路径留空', () {
      // 服务端那一列叫 audio_path，但它装的是存储键（20261129/<id>/<uuid>.m4a）。
      // 直接当本地路径用会让家长端去读一个不存在的文件，症状是「点了没反应」。
      final log = ReadAloudLog.fromJson({
        'id': 'ra_1',
        'studentId': 's1',
        'subject': '英语',
        'durationSec': 200,
        'audioPath': '20261129/s1/abc.m4a',
        'basePoints': 5,
        'points': 5,
        'submittedAt': '2026-11-29T10:00:00.000Z',
      });
      expect(log.remoteKey, '20261129/s1/abc.m4a');
      expect(log.audioPath, '');
      expect(log.hasAudio, isTrue);
    });

    test('本地记录保留本地路径与 remoteKey，round-trip 不丢', () {
      final log = ReadAloudLog(
        id: 'ra_2',
        studentId: 's1',
        subject: '语文',
        durationSec: 200,
        startedAt: '2026-11-29T09:00:00',
        submittedAt: '2026-11-29T09:05:00',
        audioPath: '/tmp/ra_2.m4a',
        remoteKey: '20261129/s1/def.m4a',
        basePoints: 5,
        points: 5,
      );
      final restored = ReadAloudLog.fromMap(log.toMap());
      expect(restored.audioPath, '/tmp/ra_2.m4a');
      expect(restored.remoteKey, '20261129/s1/def.m4a');
    });

    test('上传失败（键为空）时只剩本地路径 —— hasAudio 仍为真', () {
      final log = ReadAloudLog(
        id: 'ra_3',
        studentId: 's1',
        subject: '英语',
        durationSec: 200,
        startedAt: '2026-11-29T09:00:00',
        submittedAt: '2026-11-29T09:05:00',
        audioPath: '/tmp/ra_3.m4a',
        basePoints: 5,
        points: 5,
      );
      expect(log.remoteKey, '');
      expect(log.hasAudio, isTrue);
    });

    test('两个都空 = 没得听，界面不该显示播放键', () {
      final log = ReadAloudLog(
        id: 'ra_4',
        studentId: 's1',
        subject: '英语',
        durationSec: 200,
        startedAt: '2026-11-29T09:00:00',
        submittedAt: '2026-11-29T09:05:00',
        basePoints: 5,
      );
      expect(log.hasAudio, isFalse);
    });

    test('上传声明的 MIME 与 record 的容器一致（audio/mp4 ↔ .m4a）', () {
      // 服务端 attachments.js 的 MIME_EXT 里 audio/mp4 → .m4a。
      // 声明成 audio/aac 也能过白名单，但落盘扩展名会变 .aac 而字节是 m4a 容器。
      expect(kReadAloudAudioMime, 'audio/mp4');
    });
  });
}
