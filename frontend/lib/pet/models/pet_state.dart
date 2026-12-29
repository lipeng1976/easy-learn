/// 一只宠物的持久化状态（`pet_state` 表一行，主键 (studentId, petId)）。
///
/// §9.1 开关式叠加：这一行不存在 = 未领养，既有功能一切如常。
/// 只存宠物自己的东西（名字 / 亲密度 / 换装 / 招名 / 喂养记忆），
/// **不存积分也不存鱼干** —— 积分归主工程账本（point_ledger），
/// 鱼干与宠物流水归 pet_ledger，两处各是一笔流水的求和，
/// 与 point_model.dart「余额不单独存」的同一条规矩。
///
/// v37 起一学生可有多行（[petId] 进主键），一个孩子的多只宠物各存一行；
/// 老行没有 petId 列，[fromMap] 兜默认 'cat'（见 pet_state_v37 迁移）。
class PetState {
  final String studentId;

  /// 宠物 id（'cat' = 猫玲薇，'xiaojiu' = 猫小九）。
  /// 与 studentId 联合主键：一学生可养多只，每只一行。
  final String petId;

  final bool adopted;
  final String petName;
  final int intimacy;

  /// 领养时刻，算「相伴第 N 天」用；未领养为空串。
  final String adoptedAt;

  /// 当前穿着的套装 id（S0 = 基础装）
  final String outfitId;

  /// 已拥有的套装 id，逗号分隔
  final String ownedOutfits;

  /// 已解锁的必杀技 id，逗号分隔
  final String unlockedSkillIds;

  /// 招名自定义，JSON：{"1":"新招名", ...}；没改过的招不在里面
  final String skillNamesJson;

  /// 改名历史，JSON：{"1":["旧名",...], ...}
  final String previousNamesJson;

  final String lastFeedItem;
  final int consecutiveSameFood;
  final String lastFeedDay;

  /// v38 同口味加成守卫：上一次吃到加成的自然日（yyyy-MM-dd）。
  /// 同一天重复喂同款不再重复加成（每天至多一次）；
  /// 老行没有这一列，[fromMap] 兜默认 ''（未加成过）。
  final String lastBonusDay;

  /// 当日已抚摸次数（每日上限 10 次）
  final int dailyPetCount;

  /// 上一条流水所属自然日（yyyy-MM-dd）。
  /// 与 [dailyQuotaUsed] 同生共死：跨日即一起归零，
  /// 存两个字段而不是「查当日流水求和」，是为了让额度判断与
  /// 兑换写入在同一个事务里一眼对完，不依赖流水表的历史完整性。
  final String dailyQuotaDate;

  /// 当日已从积分划出用于兑换的点数（自然日 00:00 重置）
  final int dailyQuotaUsed;

  const PetState({
    required this.studentId,
    this.petId = 'cat',
    this.adopted = false,
    this.petName = '猫玲薇',
    this.intimacy = 0,
    this.adoptedAt = '',
    this.outfitId = 'S0',
    this.ownedOutfits = 'S0',
    this.unlockedSkillIds = '1',
    this.skillNamesJson = '{}',
    this.previousNamesJson = '{}',
    this.lastFeedItem = '',
    this.consecutiveSameFood = 0,
    this.lastFeedDay = '',
    this.lastBonusDay = '',
    this.dailyPetCount = 0,
    this.dailyQuotaDate = '',
    this.dailyQuotaUsed = 0,
  });

  Set<String> get ownedOutfitSet => ownedOutfits.isEmpty
      ? <String>{'S0'}
      : ownedOutfits.split(',').where((s) => s.isNotEmpty).toSet();

  Set<int> get unlockedSkillIdSet => unlockedSkillIds.isEmpty
      ? <int>{}
      : unlockedSkillIds
          .split(',')
          .where((s) => s.isNotEmpty)
          .map((s) => int.tryParse(s) ?? 0)
          .where((n) => n > 0)
          .toSet();

  Map<String, dynamic> toMap() => {
        'studentId': studentId,
        'petId': petId,
        'adopted': adopted ? 1 : 0,
        'petName': petName,
        'intimacy': intimacy,
        'adoptedAt': adoptedAt,
        'outfitId': outfitId,
        'ownedOutfits': ownedOutfits,
        'unlockedSkillIds': unlockedSkillIds,
        'skillNamesJson': skillNamesJson,
        'previousNamesJson': previousNamesJson,
        'lastFeedItem': lastFeedItem,
        'consecutiveSameFood': consecutiveSameFood,
        'lastFeedDay': lastFeedDay,
        'lastBonusDay': lastBonusDay,
        'dailyPetCount': dailyPetCount,
        'dailyQuotaDate': dailyQuotaDate,
        'dailyQuotaUsed': dailyQuotaUsed,
      };

  factory PetState.fromMap(Map<String, dynamic> map) => PetState(
        studentId: (map['studentId'] ?? '') as String,
        // v37 之前的老行没有 petId 列；兜默认 'cat'，
        // 与 pet_state_v37 迁移「老行 petId 填 'cat'」同一条语义。
        petId: (map['petId'] as String?) ?? 'cat',
        adopted: (map['adopted'] as num?)?.toInt() == 1,
        petName: (map['petName'] as String?) ?? '猫玲薇',
        intimacy: (map['intimacy'] as num?)?.toInt() ?? 0,
        adoptedAt: (map['adoptedAt'] as String?) ?? '',
        outfitId: (map['outfitId'] as String?) ?? 'S0',
        ownedOutfits: (map['ownedOutfits'] as String?) ?? 'S0',
        unlockedSkillIds: (map['unlockedSkillIds'] as String?) ?? '1',
        skillNamesJson: (map['skillNamesJson'] as String?) ?? '{}',
        previousNamesJson: (map['previousNamesJson'] as String?) ?? '{}',
        lastFeedItem: (map['lastFeedItem'] as String?) ?? '',
        consecutiveSameFood: (map['consecutiveSameFood'] as num?)?.toInt() ?? 0,
        lastFeedDay: (map['lastFeedDay'] as String?) ?? '',
        lastBonusDay: (map['lastBonusDay'] as String?) ?? '',
        dailyPetCount: (map['dailyPetCount'] as num?)?.toInt() ?? 0,
        dailyQuotaDate: (map['dailyQuotaDate'] as String?) ?? '',
        dailyQuotaUsed: (map['dailyQuotaUsed'] as num?)?.toInt() ?? 0,
      );

  PetState copyWith({
    String? petId,
    bool? adopted,
    String? petName,
    int? intimacy,
    String? adoptedAt,
    String? outfitId,
    String? ownedOutfits,
    String? unlockedSkillIds,
    String? skillNamesJson,
    String? previousNamesJson,
    String? lastFeedItem,
    int? consecutiveSameFood,
    String? lastFeedDay,
    String? lastBonusDay,
    int? dailyPetCount,
    String? dailyQuotaDate,
    int? dailyQuotaUsed,
  }) =>
      PetState(
        studentId: studentId,
        petId: petId ?? this.petId,
        adopted: adopted ?? this.adopted,
        petName: petName ?? this.petName,
        intimacy: intimacy ?? this.intimacy,
        adoptedAt: adoptedAt ?? this.adoptedAt,
        outfitId: outfitId ?? this.outfitId,
        ownedOutfits: ownedOutfits ?? this.ownedOutfits,
        unlockedSkillIds: unlockedSkillIds ?? this.unlockedSkillIds,
        skillNamesJson: skillNamesJson ?? this.skillNamesJson,
        previousNamesJson: previousNamesJson ?? this.previousNamesJson,
        lastFeedItem: lastFeedItem ?? this.lastFeedItem,
        consecutiveSameFood: consecutiveSameFood ?? this.consecutiveSameFood,
        lastFeedDay: lastFeedDay ?? this.lastFeedDay,
        lastBonusDay: lastBonusDay ?? this.lastBonusDay,
        dailyPetCount: dailyPetCount ?? this.dailyPetCount,
        dailyQuotaDate: dailyQuotaDate ?? this.dailyQuotaDate,
        dailyQuotaUsed: dailyQuotaUsed ?? this.dailyQuotaUsed,
      );
}