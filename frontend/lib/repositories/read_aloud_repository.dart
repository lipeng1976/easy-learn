import 'dart:typed_data';

import '../models/read_aloud_model.dart';

/// 朗读打卡记录的存储契约。
///
/// 与 [FocusRepository] 一样刻意只留写入与读回：一次朗读写入一条，
/// 之后只能按学生读回来。没有 update / delete —— 改时长等于改积分，
/// 删记录等于把孩子读过这笔抹掉，家长端会据此误判「没读」。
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
  /// `dedupeKey` 相同会被数据库拒绝：上层据此判断"今天这条素材已经发过分"。
  /// 返回是否真的写入（false = 被去重挡下）。
  Future<bool> saveReadAloudLog(ReadAloudLog log);

  /// 某学生的全部朗读记录，按提交时间**降序**。
  ///
  /// 不传时间窗 = 全部（"可以查询到所有打卡记录"）。
  Future<List<ReadAloudLog>> queryReadAloudLogs(String studentId);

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
