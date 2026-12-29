/// 宠物清单（静态定义，不含状态）。
///
/// 状态（名字/亲密度/换装…）归 pet_state 表一行；这里只描述「有哪些宠物、
/// 领养价多少、立绘在哪」—— 与 skills.dart 的 SkillDef / OutfitDef 同一条
/// 「定义与状态分离」的规矩。
///
/// 判据：
/// - [PetDef.id] 是 pet_state.petId 的取值（'cat' / 'xiaojiu'）。
/// - [PetDef.locked] = 尚未开放的宠物（列表里显示「待开放」占位卡，
///   不可领养）。2026-12-26 起「冰雪小九」下线，由「猫小九」顶替其位置。
library;

import 'pet_catalog_store.dart';

class PetDef {
  final String id;
  final String name;
  final String desc;

  /// 未领养时的展示立绘（与 AdoptPage 的立绘同源，也是「我的宠物」/主页舞台头像）。
  final String portraitAsset;

  /// 除头像图外的额外形象立绘（可空）。
  /// 打卡弹出萌宠时从「头像图 + 这里的图」里随机抽一张，见
  /// `PetController.pickEmergePortraitAsset`。
  final List<String> extraPortraits;

  /// 表情图 → 适用语气档（praise / careful / strict），键为归一化资源键。
  /// 打卡弹出互动时按 `PetCheckinTone` 从匹配的表情里随机抽，空则回退
  /// [allPortraits] → [portraitAsset]。后台目录 `expressionAssets` 优先，
  /// 未拉到目录时用这里的兜底常量。
  final Map<String, List<String>> expressionTones;

  /// 领养价（积分）。
  final int cost;

  /// 领养首包赠鱼干。
  final int welcomeFish;

  /// 未开放 = 列表占位卡，不可领养。
  final bool locked;

  /// 说话音色（Edge TTS voice id）：对话框台词按宠物自己的声音念。
  /// 猫玲薇＝俏皮少女音，猫小九＝少年音。
  final String voice;

  const PetDef({
    required this.id,
    required this.name,
    required this.desc,
    required this.portraitAsset,
    this.extraPortraits = const <String>[],
    this.expressionTones = const <String, List<String>>{},
    required this.cost,
    required this.welcomeFish,
    required this.voice,
    this.locked = false,
  });

  /// 全部可用形象：头像图在前，额外形象在后（弹出随机抽选用）。
  List<String> get allPortraits => <String>[portraitAsset, ...extraPortraits];
}

/// 全部宠物（按列表展示顺序：猫玲薇 → 猫小九 → 萌小妞）。
/// 2026-12-27 起资产按宠物名分目录（app-rule.md §7.2），立绘路径见各 def。
const List<PetDef> petDefs = <PetDef>[
  PetDef(
    id: 'cat',
    name: '猫玲薇',
    desc: '会撒娇的小猫咪，抚摸与喂养都会长亲密度',
    portraitAsset: 'assets/images/猫玲薇/猫玲薇.png',
    extraPortraits: <String>[
      'assets/images/猫玲薇/低头.png',
      'assets/images/猫玲薇/安睡.png',
      'assets/images/猫玲薇/惊讶.png',
      'assets/images/猫玲薇/招手.png',
      'assets/images/猫玲薇/生气.png',
      'assets/images/猫玲薇/祈祷.png',
    ],
    expressionTones: <String, List<String>>{
      '猫玲薇/招手.png': <String>['praise'],
      '猫玲薇/祈祷.png': <String>['praise', 'careful'],
      '猫玲薇/惊讶.png': <String>['praise', 'careful'],
      '猫玲薇/低头.png': <String>['careful', 'strict'],
      '猫玲薇/生气.png': <String>['strict'],
    },
    cost: 100,
    welcomeFish: 50,
    voice: 'zh-CN-XiaoyiNeural',
  ),
  PetDef(
    id: 'xiaojiu',
    name: '猫小九',
    desc: '金色猫耳少年，勇敢又爱冒险',
    portraitAsset: 'assets/images/猫小九/猫小九.png',
    extraPortraits: <String>[
      'assets/images/猫小九/毛茸茸.png',
      'assets/images/猫小九/委屈.png',
      'assets/images/猫小九/安睡.png',
      'assets/images/猫小九/惊讶.png',
      'assets/images/猫小九/招手.png',
      'assets/images/猫小九/生气.png',
      'assets/images/猫小九/祈祷.png',
    ],
    expressionTones: <String, List<String>>{
      '猫小九/招手.png': <String>['praise'],
      '猫小九/毛茸茸.png': <String>['praise'],
      '猫小九/惊讶.png': <String>['praise', 'careful'],
      '猫小九/祈祷.png': <String>['praise', 'careful'],
      '猫小九/委屈.png': <String>['careful', 'strict'],
      '猫小九/生气.png': <String>['strict'],
    },
    cost: 100,
    welcomeFish: 80,
    voice: 'zh-CN-YunxiaNeural',
  ),
  // 第三只：萌小妞（2026-12-27 顶替「星语小兔」占位，素材来自
  // D:/easy_learn_home/pet/萌小妞/，脚本 import_pet_assets.py 导入）。
  PetDef(
    id: 'mengxiaoniu',
    name: '萌小妞',
    desc: '元气满满的粉色小可爱，爱撒娇也爱捣蛋',
    portraitAsset: 'assets/images/萌小妞/萌小妞.png',
    extraPortraits: <String>[
      'assets/images/萌小妞/委屈.png',
      'assets/images/萌小妞/安睡.png',
      'assets/images/萌小妞/招手.png',
      'assets/images/萌小妞/生气.png',
      'assets/images/萌小妞/疑惑.png',
      'assets/images/萌小妞/祈祷.png',
    ],
    expressionTones: <String, List<String>>{
      '萌小妞/招手.png': <String>['praise'],
      '萌小妞/祈祷.png': <String>['praise', 'careful'],
      '萌小妞/疑惑.png': <String>['careful', 'strict'],
      '萌小妞/委屈.png': <String>['careful', 'strict'],
      '萌小妞/生气.png': <String>['strict'],
    },
    cost: 100,
    welcomeFish: 100,
    voice: 'zh-CN-XiaoyiNeural',
  ),
  // 第四只：蛋小粉（2026-12-28 登记，素材来自 D:/easy_learn_home/pet/蛋小粉/）。
  PetDef(
    id: 'danxiaofen',
    name: '蛋小粉',
    desc: '圆滚滚的粉色小蛋，活泼又爱闹',
    portraitAsset: 'assets/images/蛋小粉/蛋小粉.png',
    extraPortraits: <String>[
      'assets/images/蛋小粉/委屈.png',
      'assets/images/蛋小粉/安睡.png',
      'assets/images/蛋小粉/开心.png',
      'assets/images/蛋小粉/生气.png',
      'assets/images/蛋小粉/疑惑.png',
      'assets/images/蛋小粉/祈祷.png',
    ],
    expressionTones: <String, List<String>>{
      '蛋小粉/开心.png': <String>['praise'],
      '蛋小粉/祈祷.png': <String>['praise', 'careful'],
      '蛋小粉/疑惑.png': <String>['careful', 'strict'],
      '蛋小粉/委屈.png': <String>['careful', 'strict'],
      '蛋小粉/生气.png': <String>['strict'],
    },
    cost: 100,
    welcomeFish: 100,
    voice: 'zh-CN-XiaoyiNeural',
  ),
];

/// 按 id 取宠物定义；找不到返回 null。
///
/// 优先读后台目录（048），未拉到时用 [petDefs] 兜底。
PetDef? petDefById(String id) {
  for (final p in PetCatalogStore.I.pets) {
    if (p.id == id) return p;
  }
  return null;
}