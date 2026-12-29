/// §9.1 / §9.6 单向只读事件。
///
/// 既有业务模块在结算点广播这些不可变事件；PetModule 只订阅、只做表现层反应，
/// 绝不反向调用业务模块。这样「未领养 = 一切如常」是结构性保证，不是靠小心写代码。
abstract class PetReadOnlyEvent {
  const PetReadOnlyEvent();
}

/// 复习完成（结算数值已在业务侧算完，这里只携带只读快照）。
///
/// 任务 #6 打卡联动奖励：宠物侧按 [pointsEarned] 发鱼干
/// （公式在 PetConfig.fishForStudy，系数来自家长端配置；0 分不发）。
/// [paperId] 是发奖防重键的来源（一份卷只发一次，null = 不去重）。
class StudyCompleted extends PetReadOnlyEvent {
  final int minutes;
  final int pointsEarned;
  final String? topic;
  final String? paperId;

  const StudyCompleted({
    required this.minutes,
    required this.pointsEarned,
    this.topic,
    this.paperId,
  });
}

/// 打卡完成。
///
/// 任务 #6 打卡联动奖励：宠物侧按 [streakDays] 与 [allCorrect]
/// 发鱼干 —— 基础 + 全对加成（PetConfig.fishForCheckIn），
/// 到达里程碑 {7, 14, 30} 再叠加里程碑奖励（终身一次）。
/// [quizId] 是打卡发奖防重键的来源（同一份卷只发一次，null = 不去重）。
/// [wrongCount] = 这份卷答错的题数（total - score），供宠物按
/// 「全对 / 错 1-2 / 错 ≥3」分档说话；默认 0 保持旧调用方兼容。
class CheckIn extends PetReadOnlyEvent {
  final int streakDays;
  final bool allCorrect;
  final String? quizId;
  final int wrongCount;

  const CheckIn({
    required this.streakDays,
    this.allCorrect = false,
    this.quizId,
    this.wrongCount = 0,
  });
}

/// 朗读打卡完成。
///
/// 朗读不判断对错，只要打卡成功就一律鼓励：宠物侧用 praise 语气、
/// 从朗读专属鼓励池取台词（不涉及题目对错，也不发打卡鱼干奖励）。
/// [logId] 是这次朗读记录的 id，同时充当演出幂等键。
class ReadAloudCheckIn extends PetReadOnlyEvent {
  final String logId;

  const ReadAloudCheckIn({required this.logId});
}

/// 答错 / 错题记录（错题数据由业务侧照常写库，这里仅用于「绷带」表现层）
class WrongAnswer extends PetReadOnlyEvent {
  final String wrongType;

  const WrongAnswer({required this.wrongType});
}

/// 连续记录变化（含断签）
class StreakChanged extends PetReadOnlyEvent {
  final int streakDays;
  final bool broken;

  const StreakChanged({required this.streakDays, this.broken = false});
}