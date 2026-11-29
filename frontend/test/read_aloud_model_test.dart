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
}
