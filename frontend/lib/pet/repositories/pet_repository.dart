import '../models/pet_ledger_entry.dart';
import '../models/pet_state.dart';

/// 宠物模块的持久化契约。
///
/// ⚠️ 这一组**永远走本地**，不是「还没上云」，而是语义上就该在本地：
/// 宠物状态跟着这台设备上的这个孩子走，鱼干流水是本地账。
/// 与 database_service.dart「本机缓存 / 本机设置」段同一条理由 ——
/// 接到云端的话，A 学生喂养产生的亲密度会落到共享库里被 B 读到，
/// 而界面看起来完全正常。
///
/// 积分不在这份契约里：宠物消费的积分那一笔（领养扣费、兑换划出）
/// 走主工程 [PointController] 的 point_ledger，两边各记各的钱包。
abstract class PetRepository {
  /// 某孩子某只宠物的状态。还没有行时返回 null —— 「没有行」与「未领养」
  /// 是同一件事，调用方据此把 petAdopted 置 false，不凭空造一行。
  ///
  /// [petId] 省略时取该学生的第一行（老库单行语义的兼容读法）。
  Future<PetState?> queryPetState(String studentId, {String? petId});

  /// 某孩子的**全部**宠物行（v37 多宠物）。多宠物下「已领养列表」与
  /// 「哪只是当前」都从这里取，与 queryPetState 的单行语义互补。
  Future<List<PetState>> queryAllPetStates(String studentId);

  /// 写整行（主键 (studentId, petId)，存在即覆盖）。
  Future<void> savePetState(PetState state);

  /// 某孩子的宠物流水，最新的在前。
  Future<List<PetLedgerEntry>> queryPetLedger(String studentId);

  /// 追加一笔流水。返回 false 表示 id 撞上了已有记录（幂等）。
  Future<bool> insertPetLedger(PetLedgerEntry entry);

  /// 用云端数据整体替换某学生的本地缓存（先删该学生本地行再写入）。
  ///
  /// 云端是账号唯一真值：本地只做缓存，不再保留云端没有的行 ——
  /// 多台手机各自本地数据互相覆盖正是「列表信息乱」的根因（2026-12-26）。
  Future<void> replacePetData(
      String studentId, List<PetState> states, List<PetLedgerEntry> entries);
}