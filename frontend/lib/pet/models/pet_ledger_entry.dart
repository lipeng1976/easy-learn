/// §8.0 / §9.1 宠物流水条目（`pet_ledger` 表一行）。
///
/// 与主工程 `PointLedgerEntry`（point_ledger）的分工：
/// · point_ledger 记**积分**的每一笔来去（打卡、作业、兑换划出）；
/// · pet_ledger 记**鱼干与宠物消费**的每一笔来去（兑换入账、领养赠礼、
///   喂养、换装、学招）。
/// 一张表记一种钱包，两张表合起来才是「单表双币」的全貌 —— 拆开的理由
/// 与积分体系把 behaviorDeduction 单独建表一致：宠物消费会随版本膨胀，
/// 混进积分表会让明细页的筛选越来越脏。
///
/// `rate` 与 `dailyQuotaUsed` 是**快照字段**：配置改了、额度用了，
/// 历史流水不改写 —— 与 PointLedgerEntry 同一条规矩。
class PetLedgerEntry {
  final String id;
  final String studentId;

  /// exchange / adopt / welcome / skill / feed / outfit
  final String type;

  /// points / fish —— 这笔动的是哪个钱包
  final String wallet;

  /// 正数入账，负数出账
  final int amount;

  final String? fromWallet;
  final String? toWallet;

  /// 兑换当时的比例，配置变更不改历史流水
  final int? rate;

  /// 该笔发生时当日已划出的积分额度快照
  final int? dailyQuotaUsed;

  final String createdAt;

  const PetLedgerEntry({
    required this.id,
    required this.studentId,
    required this.type,
    required this.wallet,
    required this.amount,
    this.fromWallet,
    this.toWallet,
    this.rate,
    this.dailyQuotaUsed,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'studentId': studentId,
        'type': type,
        'wallet': wallet,
        'amount': amount,
        'fromWallet': fromWallet,
        'toWallet': toWallet,
        'rate': rate,
        'dailyQuotaUsed': dailyQuotaUsed,
        'createdAt': createdAt,
      };

  factory PetLedgerEntry.fromMap(Map<String, dynamic> map) => PetLedgerEntry(
        id: (map['id'] ?? '') as String,
        studentId: (map['studentId'] ?? '') as String,
        type: (map['type'] ?? '') as String,
        wallet: (map['wallet'] ?? '') as String,
        amount: (map['amount'] as num?)?.toInt() ?? 0,
        fromWallet: map['fromWallet'] as String?,
        toWallet: map['toWallet'] as String?,
        rate: (map['rate'] as num?)?.toInt(),
        dailyQuotaUsed: (map['dailyQuotaUsed'] as num?)?.toInt(),
        createdAt: (map['createdAt'] ?? '') as String,
      );
}