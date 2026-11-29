import '../models/read_aloud_model.dart';

/// 朗读打卡记录的存储契约。
///
/// 与 [FocusRepository] 一样刻意只留两个方法：一次朗读写入一条，
/// 之后只能按学生读回来。没有 update / delete —— 改时长等于改积分，
/// 删记录等于把孩子读过这笔抹掉，家长端会据此误判「没读」。
abstract class ReadAloudRepository {
  /// 写入一次打卡。
  ///
  /// `dedupeKey` 相同会被数据库拒绝：上层据此判断"今天这条素材已经发过分"。
  /// 返回是否真的写入（false = 被去重挡下）。
  Future<bool> saveReadAloudLog(ReadAloudLog log);

  /// 某学生的全部朗读记录，按提交时间**降序**。
  ///
  /// 不传时间窗 = 全部（"可以查询到所有打卡记录"）。
  Future<List<ReadAloudLog>> queryReadAloudLogs(String studentId);
}
