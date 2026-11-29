import 'dart:typed_data';

import '../models/read_aloud_model.dart';

/// 一次写入的结果。
///
/// **`points` 必须用这里的值，不能用本地算的**：服务端会按每日封顶截断，
/// 客户端算的只是预期值。用错的表现是「界面显示 +20，账本里只有 +5」，
/// 两边都不报错。
class ReadAloudSaveResult {
  const ReadAloudSaveResult({
    required this.saved,
    this.points = 0,
    this.duplicated = false,
    this.dailyCap = 0,
  });

  /// 是否真的写进了一行。`duplicated` 也算写成功（那行本来就在）。
  final bool saved;

  /// 这次实际发出去的分（服务端封顶后的值）。
  final int points;

  /// 同一次提交重复到达（重试 / 双击），服务端回的是已有的那一行。
  final bool duplicated;

  /// 服务端当前生效的每日上限；0 = 这个部署没回（本地模式）。
  final int dailyCap;

  static const failed = ReadAloudSaveResult(saved: false);
}

/// 朗读打卡记录的存储契约。
///
/// 与 [FocusRepository] 一样刻意只留写入、读回与删除：一次朗读写入一条，
/// 之后只能按学生读回来或整条删掉。**没有 update** —— 改时长等于改积分，
/// 而「删了重录」是用户能理解的动作，悄悄改一条是另一回事。
///
/// ## 音频的两条路，为什么必须分开
///
/// 录音字节存服务端存储（`IMAGE_DRIVER` 决定是磁盘还是对象存储），
/// 于是「上传」与「读取」都是网络动作，但它们**失败的性质完全不同**：
/// · 上传失败 ⇒ 打卡照常成立，只是这条没有录音（不能因此扣掉孩子读过的证据）
/// · 读取失败 ⇒ 界面上说「这段听不了」，不能假装记录不存在
/// 分成两个方法，调用方就必须分别决定怎么处置 —— 合成一个 `sync()` 的话，
/// 这两件事迟早被同一段 try/catch 一起吞掉。
abstract class ReadAloudRepository {
  /// 写入一次打卡。
  ///
  /// `id` 相同视为同一次提交（重试），不会写成两行。
  /// 同一天同一篇**可以**有多行 —— 去重那条约束已经在 035 迁移里撤掉。
  Future<ReadAloudSaveResult> saveReadAloudLog(ReadAloudLog log);

  /// 某学生的全部朗读记录，按提交时间**降序**。
  ///
  /// 不传时间窗 = 全部（"可以查询到所有打卡记录"）。
  Future<List<ReadAloudLog>> queryReadAloudLogs(String studentId);

  /// 删除一条记录；返回是否删掉了一行。
  ///
  /// 只删记录行，不动音频字节（存储层没有删除接口）。
  /// 积分冲抵不在这里 —— 那是账本侧的事，见 `PointController.revoke`。
  Future<bool> deleteReadAloudLog(String id);

  /// 上传一段录音的字节，返回**服务端存储键**。
  ///
  /// 空串 = 这个部署没有服务端存储（本地模式），调用方照常存记录、
  /// 只是这条没有远程音频可听。
  ///
  /// ⚠️ 上传必须在 `saveReadAloudLog` **之前**：记录里的 audioKey 要一起入库，
  /// 顺序反了就只能事后补一条 update，而 update 会把「时长/积分不可改」的
  /// 那条约束一起打开。
  Future<String> uploadReadAloudAudio({
    required String studentId,
    required Uint8List bytes,
    required String mimeType,
  });

  /// 按**记录 id** 取录音字节；拿不到返回 null。
  ///
  /// 收 id 而不是存储键：客户端能决定的只有「哪一行」，字节在哪儿由服务端
  /// 数据库说了算。可见范围由 RLS 决定 —— 家长听得到自己孩子，
  /// 解除结伴之后同一个 id 立刻取不到。
  Future<Uint8List?> downloadReadAloudAudio(String logId);
}
