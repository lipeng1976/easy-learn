/// §8.0 / §9.2 可配置项。
/// 这些值来自家长端配置面板 / 远程配置表，客户端不硬编码业务规则；
/// 此处仅提供「配置未下发时」的默认兜底值，方便第一版排版联调。
///
/// 接入真实配置时，把 [PetConfig.defaults] 替换为配置中心反序列化结果即可，
/// 其余业务代码零改动。配置变更只影响之后行为，不改历史流水。
class PetConfig {
  /// 领养所需积分（2026-12-27 虫子定 100；后台 pet_catalog.rules 下发覆盖）
  final int adoptCost;

  /// 兑换一个必杀技所需鱼干（2026-12-27 虫子定 100；后台 pet_catalog.rules 下发覆盖）
  final int skillFish;

  /// 1 积分 = N 鱼干（§8.0，默认 1:1）
  final int exchangeRate;

  /// 每日兑换上限，单位**积分**（§8.0，默认 200 积分/天；1:N 时最多得 200×N 鱼干）
  final int dailyExchangeLimit;

  /// 兑换粒度，积分须为其整数倍（§8.0，默认 10）
  final int exchangeStep;

  /// 认主仪式首包赠礼（鱼干，§9.2，默认 50）
  final int welcomeFish;

  /// 单次喂养消耗鱼干
  final int feedCost;

  // ===== 任务 #6 打卡联动奖励（§9.1 事件 → 鱼干）=====
  //
  // 复习/打卡完成后按真实得分发鱼干：积分那一笔已经由业务侧的
  // PointController 结算（checkinCompleted / reviewPaper 等动作），
  // 鱼干这一笔是**宠物侧自己的流水**（pet_ledger, type='reward'），
  // 两张表各记各的钱包，不互相顶替。

  /// 复习完成的鱼干系数：鱼干 = pointsEarned × reviewFishPerPoint / 100
  /// （向下取整，不足 1 条不发）。默认 0 = 复习不发鱼干（现状语义；
  /// 家长端配置下发后才生效）。
  final int reviewFishPerPoint;

  /// 每份打卡卷基础奖励鱼干。默认 10 —— 打卡是「完成」就给，不看对错。
  final int checkInFish;

  /// 打卡全对的额外鱼干（叠加在 checkInFish 上）。默认 5。
  final int checkInAllCorrectFish;

  /// 连续打卡里程碑 {7: 20, 14: 30, 30: 50}：到达里程碑额外奖励鱼干。
  /// 同一里程碑终身只发一次（判据见 PointsLedger.creditFishOnce 的防重键）。
  final Map<int, int> streakMilestoneFish;

  const PetConfig({
    this.adoptCost = 100,
    this.skillFish = 100,
    this.exchangeRate = 1,
    this.dailyExchangeLimit = 200,
    this.exchangeStep = 10,
    this.welcomeFish = 50,
    this.feedCost = 10,
    this.reviewFishPerPoint = 0,
    this.checkInFish = 10,
    this.checkInAllCorrectFish = 5,
    this.streakMilestoneFish = const {7: 20, 14: 30, 30: 50},
  });

  static const PetConfig defaults = PetConfig();

  PetConfig copyWith({
    int? adoptCost,
    int? skillFish,
    int? exchangeRate,
    int? dailyExchangeLimit,
    int? exchangeStep,
    int? welcomeFish,
    int? feedCost,
    int? reviewFishPerPoint,
    int? checkInFish,
    int? checkInAllCorrectFish,
    Map<int, int>? streakMilestoneFish,
  }) =>
      PetConfig(
        adoptCost: adoptCost ?? this.adoptCost,
        skillFish: skillFish ?? this.skillFish,
        exchangeRate: exchangeRate ?? this.exchangeRate,
        dailyExchangeLimit: dailyExchangeLimit ?? this.dailyExchangeLimit,
        exchangeStep: exchangeStep ?? this.exchangeStep,
        welcomeFish: welcomeFish ?? this.welcomeFish,
        feedCost: feedCost ?? this.feedCost,
        reviewFishPerPoint: reviewFishPerPoint ?? this.reviewFishPerPoint,
        checkInFish: checkInFish ?? this.checkInFish,
        checkInAllCorrectFish:
            checkInAllCorrectFish ?? this.checkInAllCorrectFish,
        streakMilestoneFish: streakMilestoneFish ?? this.streakMilestoneFish,
      );

  int fishFor(int points) => points * exchangeRate;

  /// 复习完成应发鱼干 = pointsEarned × 系数 / 100 向下取整（0 分不发）。
  int fishForStudy(int pointsEarned) {
    if (pointsEarned <= 0) return 0;
    return pointsEarned * reviewFishPerPoint ~/ 100;
  }

  /// 打卡完成应发鱼干：基础 + 全对加成。
  int fishForCheckIn({required bool allCorrect}) =>
      checkInFish + (allCorrect ? checkInAllCorrectFish : 0);

  /// 里程碑奖励（无里程碑返回 0）。
  int fishForMilestone(int streakDays) =>
      streakMilestoneFish[streakDays] ?? 0;
}