/// §8.6 必杀技清单（定案 8 条 + 2026-12-25 新增第 9 条冰莲环爆）。
///
/// 玩法定义（[skills]）只在这里；**播放素材登记不在这里** —— 2026-12-26 起
/// 视频不再打进 APK，清单的唯一真值是
/// `lib/pet/data/pet_skill_video_source.dart` 的 [PetSkillVideoSource] 列表，
/// 靠 id 关联；后续视频到位 = 在那边加一条，不改本文件也不改业务代码。
///
/// 2026-12-27 起按宠物分技能（app-rule.md §7.2 拍板 d）：
/// - [SkillDef.petId] 为 null = 全局共享招（任何宠物都能学，首包送的就是它）；
///   非 null = 该宠物专属（只出现在该宠物的必杀技列表里）。
/// - 技能 id 全局连续编号（1..13）：unlockedSkillIds / pet_state / 云端 046
///   的「已学会集合」语义不变，不需要 DB 迁移。
library;

import 'pet_catalog_store.dart';

class SkillDef {
  final int id;
  final String name;
  final int price; // 鱼干，§8.5 硬约束：只允许扣 wallet='fish'
  final String form; // base / ice
  final bool owned;
  final bool demo;
  final bool fixed; // 示范招，免费且不可改名
  final bool gate; // 需先解锁 id 比它小的全部招（第 8 条：需前 7 招全解锁）

  /// 专属宠物 id（petDefs 的 id）；null = 全局共享招。
  final String? petId;

  const SkillDef({
    required this.id,
    required this.name,
    required this.price,
    required this.form,
    this.owned = false,
    this.demo = false,
    this.fixed = false,
    this.gate = false,
    this.petId,
  });

  bool get isIce => form == 'ice';
}

const List<SkillDef> skills = [
  SkillDef(id: 1, name: '小鱼干冲击', price: 100, form: 'base', owned: true, demo: true, fixed: true),
  SkillDef(id: 2, name: '毛毛球滚攻', price: 100, form: 'base'),
  SkillDef(id: 3, name: '喵喵三连击', price: 100, form: 'base'),
  SkillDef(id: 4, name: '冰结界', price: 100, form: 'ice', petId: 'cat'),
  SkillDef(id: 5, name: '霜龙穿刺', price: 100, form: 'ice', petId: 'cat'),
  SkillDef(id: 6, name: '流星猫尾拍', price: 100, form: 'base'),
  SkillDef(id: 7, name: '龙牙碎星', price: 100, form: 'ice', petId: 'cat'),
  SkillDef(id: 8, name: '猫玲薇终极觉醒', price: 100, form: 'ice', gate: true, petId: 'cat'),
  SkillDef(id: 9, name: '冰莲环爆', price: 100, form: 'ice', petId: 'cat'),
  // 猫小九专属（2026-12-27 登记，视频源 D:/easy_learn_home/pet/猫小九/skill/）
  SkillDef(id: 10, name: '冰狐虚影', price: 100, form: 'ice', petId: 'xiaojiu'),
  SkillDef(id: 11, name: '霜天星陨', price: 100, form: 'ice', petId: 'xiaojiu'),
  // 萌小妞专属（2026-12-27 登记，视频源 D:/easy_learn_home/pet/萌小妞/skill/）
  SkillDef(id: 12, name: '星光蓄力', price: 100, form: 'base', petId: 'mengxiaoniu'),
  SkillDef(id: 13, name: '爱心光波', price: 100, form: 'base', petId: 'mengxiaoniu'),
  // 蛋小粉专属（2026-12-28 登记，视频源 D:/easy_learn_home/pet/蛋小粉/skill/）
  SkillDef(id: 14, name: '爆炸箭', price: 100, form: 'base', petId: 'danxiaofen'),
  SkillDef(id: 15, name: '飓风之力', price: 100, form: 'base', petId: 'danxiaofen'),
];

/// 某只宠物可见的技能：全局招 + 该宠物专属招（按 id 升序）。
/// 优先读后台目录（048），未拉到时用 [skills] 兜底。
List<SkillDef> skillsForPet(String petId) => PetCatalogStore.I.skills
    .where((s) => s.petId == null || s.petId == petId)
    .toList(growable: false);

/// 某只宠物**可见**的必杀技：只保留有视频的招（2026-12-27 定）。
///
/// 没有视频的招（如 1/2/3/6）不在界面显示，也不计入「已学会 x/y」；
/// 后续后台在 `pet-catalog.json` 增招并配好视频后，前台刷新即可见。
List<SkillDef> visibleSkillsForPet(String petId) => skillsForPet(petId)
    .where((s) => PetCatalogStore.I.skillHasVideo(s.id))
    .toList(growable: false);

/// gate 招的前置：同宠物（全局 + 专属）里 id 比它小的**可见**招。
/// 不要再用 `skills.length - 1` 当门禁数量 —— 追加新招会把 gate 的门槛一起抬高。
List<SkillDef> gatePrerequisites(SkillDef s) => s.gate
    ? visibleSkillsForPet(s.petId ?? '')
        .where((x) => x.id < s.id)
        .toList(growable: false)
    : const <SkillDef>[];

/// 按 id 取技能定义；找不到返回 null。
SkillDef? skillDefById(int id) {
  for (final s in PetCatalogStore.I.skills) {
    if (s.id == id) return s;
  }
  return null;
}

/// §3.3.1 套装预设（MVP 一次选「一套」，不做分层自由组合）。
/// [petId] 非 null = 该宠物专属套装；null = 全局。当前 4 套全部是猫玲薇专属
/// （素材只有猫玲薇的），萌小妞/猫小九暂无套装 —— 托盘按 [outfitsForPet] 过滤。
class OutfitDef {
  final String id;
  final String name;
  final String asset;
  final int price; // 鱼干；0 = 已拥有
  final String? tag;

  /// 专属宠物 id；null = 全局套装。
  final String? petId;

  const OutfitDef({
    required this.id,
    required this.name,
    required this.asset,
    required this.price,
    this.tag,
    this.petId,
  });
}

const List<OutfitDef> outfits = [
  OutfitDef(id: 'S0', name: '基础装', asset: 'assets/images/猫玲薇/猫玲薇.png', price: 0, petId: 'cat'),
  OutfitDef(id: 'S1', name: '绒球头绳', asset: 'assets/images/猫玲薇/outfit_redpom.png', price: 80, tag: '新', petId: 'cat'),
  OutfitDef(id: 'S2', name: '冰晶手环', asset: 'assets/images/猫玲薇/outfit_icebracelet.png', price: 120, petId: 'cat'),
  OutfitDef(id: 'S3', name: '厚绒披肩', asset: 'assets/images/猫玲薇/outfit_wintercape.png', price: 150, petId: 'cat'),
];

/// 某只宠物的换装托盘：全局套装 + 该宠物专属套装（按列表顺序）。
/// 优先读后台目录（048），未拉到时用 [outfits] 兜底。
List<OutfitDef> outfitsForPet(String petId) => PetCatalogStore.I.outfits
    .where((o) => o.petId == null || o.petId == petId)
    .toList(growable: false);