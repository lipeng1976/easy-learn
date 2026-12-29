import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:get/get.dart';

import '../../controllers/auth_controller.dart';
import '../config/pet_config.dart';
import '../data/dialogue_repository.dart';
import '../data/pet_catalog_store.dart';
import '../data/pet_cloud_sync.dart';
import '../data/pet_defs.dart';
import '../data/skills.dart';
import '../models/pet_state.dart';
import '../repositories/pet_repository.dart';
import 'event_bus.dart';
import 'events.dart';
import 'name_policy.dart';
import 'points_ledger.dart';

/// §9.1 开关式叠加架构的核心：只持有宠物状态，不持有 points / fish / 业务账本。
///
/// petAdopted=false 时：所有现有功能照常，宠物入口一个都不出现；
/// onReadOnlyEvent 直接 return，不产生任何副作用。
/// petAdopted=true 时：只叠加表现层，不修改积分公式/复习结算/错题记录。
///
/// 合入主工程的改造（与评审版的差异）：
/// · ledger 的 chargeAdoption / debitFish / exchangePoints 已异步化，
///   全部 await —— 钱落库成功才置状态，不凭内存里的数字认主。
/// · 学生身份注入 [studentId]（默认走 AuthController，与主工程同一条路）。
/// · 领养/喂养/换装/解锁招名/每日抚摸等**一切影响持久状态的动作**
///   成功后都 `_persist()`，把整行写回 pet_state 表；
///   未领养（[PetState] 无行）时 persist 是空操作，未领养零影响。
enum PetMood { happy, neutral, sad }

/// 结算爬出弹层的语气档位（按这份卷答错题数分档，虫子 2026-12-26 定）：
/// - [praise]：全对，崇拜式赞美；
/// - [careful]：错 1~2 题，提醒做题认真细致；
/// - [strict]：错 ≥3 题，批评语气。
///
/// 判据只此一处，控制器选台词与弹层配色/形状都读它。
enum PetCheckinTone { praise, careful, strict }

PetCheckinTone petCheckinToneOf(int wrongCount) {
  if (wrongCount <= 0) return PetCheckinTone.praise;
  if (wrongCount <= 2) return PetCheckinTone.careful;
  return PetCheckinTone.strict;
}

/// 语气档位对应的台词 id 前缀（与 JSON `checkin_tone` 池逐字对齐）。
String petCheckinToneIdPrefix(PetCheckinTone tone) => switch (tone) {
      PetCheckinTone.praise => 'checkin_praise',
      PetCheckinTone.careful => 'checkin_careful',
      PetCheckinTone.strict => 'checkin_strict',
    };

/// 语气档在目录 `expressionAssets[].tones` 里的名字（与枚举逐字对齐）。
String? petCheckinToneName(PetCheckinTone? tone) => switch (tone) {
      PetCheckinTone.praise => 'praise',
      PetCheckinTone.careful => 'careful',
      PetCheckinTone.strict => 'strict',
      null => null,
    };

/// 一只宠物在内存里的全部易变状态（切换宠物时暂存/恢复用）。
///
/// 只放「跟着宠物走」的字段；业务会话字段（streakDays/lastStudyMinutes/
/// yesterdayStudyMinutes/lastWrongType/todayTopic）不属于任何一只宠物，
/// 不在此快照内 —— 它们跨宠物共享，是当日学习事实。
class _PetMem {
  final String petId;
  final String petName;
  final int intimacy;
  final String outfitId;
  final Set<String> ownedOutfits;
  final Set<int> unlockedSkillIds;
  final Map<int, String> skillNames;
  final Map<int, List<String>> previousNames;
  final String lastFeedItem;
  final int consecutiveSameFood;
  final String lastFeedDay;

  /// v38 同口味加成守卫：上一次吃到加成的自然日（每天至多一次）。
  /// 与 lastFeedDay 同生共死，切换宠物时不串台。
  final String lastBonusDay;
  final int dailyPetCount;
  final bool fedToday;
  final bool brokenStreak;
  final DateTime? adoptedAt;
  final List<String> recentFoods;

  const _PetMem({
    required this.petId,
    required this.petName,
    required this.intimacy,
    required this.outfitId,
    required this.ownedOutfits,
    required this.unlockedSkillIds,
    required this.skillNames,
    required this.previousNames,
    required this.lastFeedItem,
    required this.consecutiveSameFood,
    required this.lastFeedDay,
    required this.lastBonusDay,
    required this.dailyPetCount,
    required this.fedToday,
    required this.brokenStreak,
    required this.adoptedAt,
    required this.recentFoods,
  });
}

class PetController extends GetxController {
  PetController({
    PointsLedger? ledger,
    PetEventBus? bus,
    DialogueRepository? dialogues,
    PetConfig? config,
    this._repository,
    this._studentId,
    math.Random? emergeRandom,
  })  : ledger = ledger ?? _findOrThrow<PointsLedger>(),
        bus = bus ?? _findOrThrow<PetEventBus>(),
        dialogues = dialogues ?? DialogueRepository(),
        _emergeRandom = emergeRandom ?? math.Random() {
    if (config != null) this.ledger.configRx.value = config;
  }

  static T _findOrThrow<T>() {
    final found = Get.isRegistered<T>() ? Get.find<T>() : null;
    if (found == null) {
      throw StateError('$T 未注册：先在 bindings/初始化处 Get.put，再取宠物控制器。');
    }
    return found;
  }

  /// 双币账本适配层：积分归主工程 point_ledger，鱼干归 pet_ledger
  final PointsLedger ledger;
  final PetEventBus bus;
  final DialogueRepository dialogues;
  final namePolicy = NamePolicy();

  PetConfig get config => ledger.config;

  final PetRepository? _repository;
  final String Function()? _studentId;

  /// 弹出萌宠随机抽形象用的随机数源（测试可注入固定种子）。
  final math.Random _emergeRandom;

  /// 当前学生 id。与 student_controller 同一条路：AuthController.currentUser。
  String get currentStudentId =>
      _studentId != null
          ? _studentId()
          : (Get.isRegistered<AuthController>()
              ? Get.find<AuthController>().currentUser.value?.id ?? ''
              : '');

  // ===== §9.1 开关：只在领养仪式完成时置 true，无自动开启路径 =====
  final petAdopted = false.obs;

  // ===== §9.5 宠物状态与记忆槽（不含业务货币） =====
  final petName = '猫玲薇'.obs;
  final intimacy = 0.obs;
  final outfitId = 'S0'.obs;
  final ownedOutfits = <String>{'S0'}.obs;
  final unlockedSkillIds = <int>{1}.obs;

  /// 是否临时放开必杀技（2026-12-27 曾短暂放开，同日恢复后台规则）。
  /// false = 按后台 `rules.skillFish` 用鱼干兑换、受 gate 前置限制；
  /// 后台规则的领养价 / 兑换价由 [PetCatalogStore] 从 `/data/pet/catalog` 读取。
  static bool kAllSkillsUnlocked = false;

  /// 技能是否已可用；放开期间恒 true。
  bool isSkillUnlocked(int id) =>
      kAllSkillsUnlocked || unlockedSkillIds.contains(id);

  /// 顶部「已学会 X/Y」的计数；放开期间按当前宠物的技能数满额显示。
  int unlockedSkillCount() {
    final visible = visibleSkillsForPet(activePetId.value);
    return kAllSkillsUnlocked
        ? visible.length
        : visible.where((s) => unlockedSkillIds.contains(s.id)).length;
  }

  /// §8.6.2 命名权：自定义招名 + previous_names 历史（不重复）
  final skillNames = <int, String>{}.obs;
  final previousNames = <int, List<String>>{}.obs;

  final bubbleText = ''.obs;
  final bubbleTone = PetCheckinTone.praise.obs; // 结算台词语气档（配色/形状同源）

  /// 最近一次处理过的打卡事件对应的 quizId；空 = 还没处理过。
  ///
  /// 结算演出（PetCheckInEmerge）据此等「这一份卷自己的台词」写进
  /// [bubbleText] 之后才爬出。没有它时：交卷结果先落 `run.result`，而
  /// CheckIn 事件要等积分记账后才发，浮层先演、气泡里是上一次的旧台词，
  /// 事件到了一闪换成新台词（用户 2026-12-26 报「第一句闪过去没看清」）。
  final lastCheckinQuizId = ''.obs;
  final showCompanionOverlay = true.obs; // §9.4 可一键隐藏
  final feynmanOpen = false.obs; // §9.4 费曼复述学生纠正入口
  final dailyPetCount = 0.obs;
  final lastFeedItem = ''.obs;
  final consecutiveSameFood = 0.obs;
  final lastStudyMinutes = 0.obs; // 今日复习分钟（真实值）
  final yesterdayStudyMinutes = 0.obs; // 昨日复习分钟（真实值，用于算 diff）
  final streakDays = 3.obs;
  final lastWrongType = ''.obs;
  final todayTopic = ''.obs; // 当日知识点（真实值，不拿错题类型顶替）

  // ===== v37 多宠物：已领养列表与活动宠物 =====
  //
  // adoptedPets 是「哪些宠物 id 已领养」的响应式真值（默认含 'cat'，
  // 与单只时代「未领养时 petName=猫玲薇」的默认形状同义）；
  // activePetId 是当前正在养的那只。单只宠物时二者恒等，
  // 一切单只语义（canAdopt/adopt/…）走活动宠物，不破坏旧行为。
  final adoptedPets = <String>{}.obs;
  final activePetId = 'cat'.obs;

  final _recentFoods = <String>[];
  final _toast = ''.obs;
  String get toast => _toast.value;

  bool _brokenStreak = false;
  bool _fedToday = false;
  String _lastFeedDay = ''; // V2-004：按自然日累计连续同款天数
  String _lastBonusDay = ''; // v38：同口味加成守卫，每天至多一次
  DateTime? _adoptedAt;

  // ===== v37 多宠物：内存态快照（切换宠物时暂存/恢复用） =====
  final Map<String, _PetMem> _mems = <String, _PetMem>{};
  final _adoptedIds = <String>{}; // 已领养 petId（只认真实领养过的行，不做默认猫）

  @override
  void onInit() {
    super.onInit();
    bus.subscribe(onReadOnlyEvent);
    ledger.adoptedNameHint = () => petName.value;
  }

  @override
  void onClose() {
    bus.unsubscribe(onReadOnlyEvent);
    super.onClose();
  }

  bool get canAdopt => ledger.points.value >= config.adoptCost;
  int get adoptShortfall => (config.adoptCost - ledger.points.value).clamp(0, 1 << 30);

  // ===== v37 多宠物：按宠物 id 的领养判定 =====
  //
  // 单只时代 canAdopt/adoptShortfall 是「全局的」（config.adoptCost 恒定），
  // 多宠物下每只宠物的价不同（cat 50 / ice 120），判定必须带宠物 id。
  // 单只语义不破坏：cat 的 cost 与 config.adoptCost 默认同值。

  /// 某只宠物是否已领养。
  bool hasPet(String petId) => _adoptedIds.contains(petId);

  /// 活动宠物是否就是这只（页面据此显示「当前」标记）。
  bool isCurrent(String petId) => petId == activePetId.value;

  /// 某只宠物的领养价：049 起统一由后台 pet_catalog.rules.adoptPoints 决定，
  /// 不按宠物分价（便于后台调价，前台无需发版）。
  int adoptCostFor(String petId) => PetCatalogStore.I.rules.adoptPoints;

  /// 某只宠物是否领养得起。
  bool canAdoptFor(String petId) =>
      ledger.points.value >= adoptCostFor(petId);

  /// 某只宠物还差多少积分。
  int adoptShortfallFor(String petId) =>
      (adoptCostFor(petId) - ledger.points.value).clamp(0, 1 << 30);

  /// 可领养 yet 未领养的宠物 id（列表卡「可领养」标记用）。
  List<String> get adoptableIds => PetCatalogStore.I.pets
      .where((p) => !p.locked && !_adoptedIds.contains(p.id))
      .map((p) => p.id)
      .toList();

  /// 已领养 petId 的响应式快照（页面列表据此渲染「已有/当前」标记）。
  List<String> get adoptedIds => adoptedPets.toList();

  /// §3.5 三档情绪：近 24h 有复习/喂养→开心；24-48h→平淡；断签→委屈
  PetMood get mood {
    if (!petAdopted.value) return PetMood.neutral;
    if (_brokenStreak) return PetMood.sad;
    if (lastStudyMinutes.value > 0 || dailyPetCount.value > 0 || _fedToday) {
      return PetMood.happy;
    }
    return PetMood.neutral;
  }

  /// §3.5 交叉约束：委屈变体只对 S0 出；穿戴套装时统一回落 S0 对应情绪态。
  /// 立绘跟着活动宠物走：非猫玲薇用图鉴里的自己的立绘，不能套猫玲薇的
  /// 换装/情绪资产（否则切到猫小九后「我的宠物」卡与主页舞台仍是猫玲薇）。
  String get portraitAsset {
    final petId = activePetId.value;
    if (petId != 'cat') {
      return petDefById(petId)?.portraitAsset ?? outfitsForPet(petId).first.asset;
    }
    if (mood == PetMood.sad) return 'assets/images/猫玲薇/pet_maolingwei_sad.png';
    for (final o in outfitsForPet(petId)) {
      if (o.id == outfitId.value) return o.asset;
    }
    return outfitsForPet(petId).first.asset;
  }

  String get icePortraitAsset => 'assets/images/猫玲薇/pet_maolingwei_ice.png';

  /// 弹出萌宠时按语气选一张形象：
  ///   ① 目录 `expressionAssets[].tones` 命中 [tone] 的表情里随机；
  ///   ② 没有匹配标签（旧目录 / 新宠物还没配表情）回退 [PetDef.allPortraits] 随机；
  ///   ③ 连形象都没有才回退当前立绘 [portraitAsset]。
  ///
  /// 穿戴服饰与表情互动的边界（2026-12-27 拍板）：主页/资料页静态展示
  /// [portraitAsset]（含换装整图），打卡互动弹层只从 `allPortraits`
  /// （主图 + 表情图）抽，绝不把换装整图混进候选池。
  /// 每次弹层起演调用一次，演出中不再变。
  String pickEmergePortraitAsset([PetCheckinTone? tone]) {
    final def = petDefById(activePetId.value);
    final pool = <String>[...?def?.allPortraits];
    if (pool.isEmpty) return portraitAsset;
    final toneName = petCheckinToneName(tone);
    if (toneName != null) {
      final tones = def?.expressionTones ?? const <String, List<String>>{};
      final matched = pool
          .where((a) =>
              (tones[_assetKey(a)] ?? const <String>[]).contains(toneName))
          .toList(growable: false);
      if (matched.isNotEmpty) {
        return matched[_emergeRandom.nextInt(matched.length)];
      }
    }
    return pool[_emergeRandom.nextInt(pool.length)];
  }

  /// 与 `normalizeAssetKey` 同规则；放在这里避免 domain → data 的反向依赖。
  static String _assetKey(String asset) => asset.startsWith('assets/images/')
      ? asset.substring('assets/images/'.length)
      : asset;

  /// §3.4 心情条由真实宠物状态驱动（非硬编码）
  double get moodValue {
    if (!petAdopted.value) return 0.0;
    return switch (mood) {
      PetMood.happy => 0.92,
      PetMood.neutral => 0.62,
      PetMood.sad => 0.28,
    };
  }

  /// §3.4 亲密度条封顶不归零（满 100 保持满格）
  double get intimacyProgress => (intimacy.value.clamp(0, 100)) / 100.0;

  /// 最近一次成功加载（init）的学生 id。
  ///
  /// [ensureLoaded] 据此判断「当前学生是否已经加载过」：
  /// · 同一学生重复调用 = 空操作；
  /// · 换账号 / 登出复位（[reset] 把它清空）后会重新 [init] ——
  ///   否则旧逻辑是「注册一次就再也不 reload」，登出重登后宠物一直停在
  ///   未领养态（2026-12-26 用户报：重装后猫玲薇变成没领养）。
  String? _loadedSid;
  bool _initRunning = false;

  /// 云端拉取失败后的短暂退避：`ensureLoaded` 会被页面 build 反复调用，
  /// 断网时不能每次 build 都打一次 `/data/pet/sync`。
  DateTime? _retryNotBefore;

  /// 幂等加载：当前学生未加载过时执行 [init]。
  Future<void> ensureLoaded() async {
    final sid = currentStudentId;
    if (sid.isEmpty || _loadedSid == sid || _initRunning) return;
    final wait = _retryNotBefore;
    if (wait != null && DateTime.now().isBefore(wait)) return;
    _initRunning = true;
    try {
      final ok = await init();
      _retryNotBefore =
          ok ? null : DateTime.now().add(const Duration(seconds: 5));
    } finally {
      _initRunning = false;
    }
  }

  /// 启动：加载台词库 → 拉云端宠物状态覆盖本地缓存 → 从库里恢复 → 刷新双币账本。
  ///
  /// 先取真值再说话：petAdopted 由 pet_state 行是否存在决定，
  /// 不靠上一次会话残留的内存值 —— 换设备/重装后孩子看到「未领养」
  /// 是事实，比「记得自己养过猫」诚实。
  ///
  /// 返回 false 表示云端拉取失败（本地缓存可能已被 v40 清空），
  /// 调用方不记已加载，5 秒后会再试。
  Future<bool> init() async {
    final sid = currentStudentId;
    await dialogues.load();
    final repo = _repository;
    var synced = true;
    if (repo is SyncedPetRepository) {
      // 云端是账号唯一真值：拉下来整体替换本地缓存（失败静默保持本地，
      // 成功后云端没有的本地脏行会被清掉）。换台手机/覆盖安装都一致。
      synced = await repo.pullIntoLocal(sid);
    }
    await _restoreFromDb();
    await ledger.reload();
    bubbleText.value = dialogues.byId('adopt_1', _memo);
    if (sid.isNotEmpty && synced) _loadedSid = sid;
    return synced;
  }

  /// 从 pet_state 行恢复内存状态。没有行 = 未领养，形状保持默认。
  ///
  /// v37 多宠物：恢复**全部行**，把每只宠物的状态存进 [_mems]，
  /// 再把活动宠物（[PointsLedger.selectActivePetState] 确定性选取）
  /// 应用为当前内存态。单只行时与旧语义逐字等价。
  Future<void> _restoreFromDb() async {
    final repo = _repository;
    if (repo == null) return;
    final sid = currentStudentId;
    if (sid.isEmpty) return;
    final states = await repo.queryAllPetStates(sid);
    _adoptedIds.clear();
    _mems.clear();
    for (final state in states) {
      _adoptedIds.add(state.petId);
      _mems[state.petId] = _PetMem(
        petId: state.petId,
        petName: state.petName,
        intimacy: state.intimacy,
        outfitId: state.outfitId,
        ownedOutfits: state.ownedOutfitSet,
        unlockedSkillIds: state.unlockedSkillIdSet,
        skillNames: _parseSkillNames(state.skillNamesJson),
        previousNames: _parsePreviousNames(state.previousNamesJson),
        lastFeedItem: state.lastFeedItem,
        consecutiveSameFood: state.consecutiveSameFood,
        lastFeedDay: state.lastFeedDay,
        lastBonusDay: state.lastBonusDay,
        dailyPetCount: state.dailyPetCount,
        fedToday: false, // 会话内状态，不跨进程恢复
        brokenStreak: false,
        adoptedAt: DateTime.tryParse(state.adoptedAt),
        // v38：跨进程恢复时回填「上次喂的是什么」。
        // 行里的 lastFeedItem 已持久化，恢复后 [feed] 的同款判定
        // （_recentFoods.last == item）才能与内存路径一致 ——
        // 否则「昨天喂同款、今天再喂同款」永远连不上连续计数。
        recentFoods: state.lastFeedItem.isEmpty
            ? const <String>[]
            : <String>[state.lastFeedItem],
      );
    }
    if (states.isEmpty) {
      // 云端/缓存为空 = 未领养：清掉可能残留的上一账号/上一学生的内存态，
      // 否则列表会继续显示旧宠物（「还在显示本地的」来源之一）。
      adoptedPets.clear();
      petAdopted.value = false;
      activePetId.value = 'cat';
      petName.value = '猫玲薇';
      intimacy.value = 0;
      outfitId.value = 'S0';
      ownedOutfits.assignAll({'S0'});
      unlockedSkillIds.assignAll({1});
      skillNames.clear();
      previousNames.clear();
      return;
    }
    // adoptedPets 与活动宠物：与 ledger 同一套选取规矩（领养最早优先）。
    final active = PointsLedger.selectActivePetState(states);
    // 只认库里真实存在的行：以前无条件 add('cat')，会让「只有猫小九」
    // 的账号在列表里凭空多一张「猫玲薇 · 已有」卡；点它 switchPet 找不到
    // 内存态直接 return，进去还是当前那只小九（2026-12-26 用户报）。
    adoptedPets.assignAll(_adoptedIds);
    if (active != null) {
      activePetId.value = active.petId;
      _applyMem(_mems[active.petId]!);
      petAdopted.value = active.adopted;
    }
  }

  /// 把某只宠物的内存态应用到响应式字段（切换宠物 / 恢复时使用）。
  void _applyMem(_PetMem mem) {
    petName.value = mem.petName;
    intimacy.value = mem.intimacy;
    outfitId.value = mem.outfitId;
    ownedOutfits.assignAll(mem.ownedOutfits);
    unlockedSkillIds.assignAll(mem.unlockedSkillIds);
    skillNames.assignAll(mem.skillNames);
    previousNames.assignAll(mem.previousNames);
    lastFeedItem.value = mem.lastFeedItem;
    consecutiveSameFood.value = mem.consecutiveSameFood;
    _lastFeedDay = mem.lastFeedDay;
    _lastBonusDay = mem.lastBonusDay;
    dailyPetCount.value = mem.dailyPetCount;
    _fedToday = mem.fedToday;
    _brokenStreak = mem.brokenStreak;
    _adoptedAt = mem.adoptedAt;
    _recentFoods
      ..clear()
      ..addAll(mem.recentFoods);
  }

  /// 把当前活动宠物的内存态存进 [_mems]（切换前调用）。
  void _snapshot() {
    final id = activePetId.value;
    _mems[id] = _PetMem(
      petId: id,
      petName: petName.value,
      intimacy: intimacy.value,
      outfitId: outfitId.value,
      ownedOutfits: ownedOutfits.toSet(),
      unlockedSkillIds: unlockedSkillIds.toSet(),
      skillNames: Map.of(skillNames),
      previousNames: {
        for (final e in previousNames.entries) e.key: List.of(e.value),
      },
      lastFeedItem: lastFeedItem.value,
      consecutiveSameFood: consecutiveSameFood.value,
      lastFeedDay: _lastFeedDay,
      lastBonusDay: _lastBonusDay,
      dailyPetCount: dailyPetCount.value,
      fedToday: _fedToday,
      brokenStreak: _brokenStreak,
      adoptedAt: _adoptedAt,
      recentFoods: List.of(_recentFoods),
    );
  }

  /// v37 多宠物：切换到另一只已领养的宠物。
  ///
  /// 先把当前宠物的内存态暂存，再恢复目标宠物 —— 会话内的
  /// 「今天已抚摸/已喂养/断签」等跟着宠物走，不串台。
  Future<void> switchPet(String petId) async {
    if (petId == activePetId.value) return;
    if (!_adoptedIds.contains(petId)) return;
    _snapshot();
    // 已领养但内存态缺失（历史数据/旧版本残留）时，不能静默留在原宠物 ——
    // 那样点「猫玲薇」会打开猫小九。用该宠物的定义名落一份默认态。
    final mem = _mems[petId] ?? _defaultMem(petId);
    _mems[petId] = mem;
    activePetId.value = petId;
    _applyMem(mem);
    await _persist();
    bubbleText.value = dialogues.byId('adopt_1', _memo);
  }

  _PetMem _defaultMem(String petId) => _PetMem(
        petId: petId,
        petName: petDefById(petId)?.name ?? petName.value,
        intimacy: 0,
        outfitId: 'S0',
        ownedOutfits: {'S0'},
        // 首包示范招按宠物分（2026-12-27 拍板 d）：全局招 + 该宠物专属招里
        // 带 owned/demo 标记的（当前只有 id 1 全局示范招）。
        unlockedSkillIds: skillsForPet(petId)
            .where((s) => s.owned)
            .map((s) => s.id)
            .toSet(),
        skillNames: {},
        previousNames: {},
        lastFeedItem: '',
        consecutiveSameFood: 0,
        lastFeedDay: '',
        lastBonusDay: '',
        dailyPetCount: 0,
        fedToday: false,
        brokenStreak: false,
        adoptedAt: null,
        recentFoods: const [],
      );

  /// 某只宠物显示用的名字：当前活动宠物读响应式真值 [petName]，
  /// 其余已领养宠物读内存快照。列表卡用它，不再拿静态 `PetDef.name` 顶替
  /// —— 领养时改过名的（如猫小九改成小九）列表与主页才会一致。
  String petNameOf(String petId) {
    if (petId == activePetId.value) return petName.value;
    return _mems[petId]?.petName ?? petDefById(petId)?.name ?? '';
  }

  Map<int, String> _parseSkillNames(String json) {
    if (json.isEmpty) return {};
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return {
        for (final e in map.entries)
          int.tryParse(e.key) ?? 0: e.value.toString(),
      }..removeWhere((k, _) => k == 0);
    } catch (_) {
      return {};
    }
  }

  Map<int, List<String>> _parsePreviousNames(String json) {
    if (json.isEmpty) return {};
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return {
        for (final e in map.entries)
          int.tryParse(e.key) ?? 0:
              (e.value as List).map((v) => v.toString()).toList(),
      }..removeWhere((k, _) => k == 0);
    } catch (_) {
      return {};
    }
  }

  /// 把当前活动宠物的状态写回 pet_state 表（主键 (studentId, petId)）。
  ///
  /// 未领养（无行）或未注入仓储时空操作 —— 未领养零影响的结构性保证：
  /// 宠物模块的一切持久化都经过这一道门，petAdopted=false 时它什么都不写。
  Future<void> _persist() async {
    final repo = _repository;
    if (repo == null) return;
    final sid = currentStudentId;
    if (sid.isEmpty) return;
    final petId = activePetId.value;
    await repo.savePetState(
      PetState(
        studentId: sid,
        petId: petId,
        adopted: petAdopted.value,
        petName: petName.value,
        intimacy: intimacy.value,
        adoptedAt: _adoptedAt?.toIso8601String() ?? '',
        outfitId: outfitId.value,
        ownedOutfits: ownedOutfits.join(','),
        unlockedSkillIds: unlockedSkillIds.join(','),
        skillNamesJson: jsonEncode({
          for (final e in skillNames.entries) '${e.key}': e.value,
        }),
        previousNamesJson: jsonEncode({
          for (final e in previousNames.entries) '${e.key}': e.value,
        }),
        lastFeedItem: lastFeedItem.value,
        consecutiveSameFood: consecutiveSameFood.value,
        lastFeedDay: _lastFeedDay,
        lastBonusDay: _lastBonusDay,
        dailyPetCount: dailyPetCount.value,
      ),
    );
  }

  /// 记忆槽只提供真实数据；无数据的键不写入，触发同池 fallback
  Map<String, String> get _memo {
    final m = <String, String>{
      'name': petName.value,
      'streak': '${streakDays.value}',
      'minutes': '${lastStudyMinutes.value}',
      'item': lastFeedItem.value,
      'intimacy': '${intimacy.value}',
    };
    final diff = lastStudyMinutes.value - yesterdayStudyMinutes.value;
    if (lastStudyMinutes.value > 0 && diff > 0) m['diff'] = '$diff';
    if (lastWrongType.value.isNotEmpty) m['wrong_type'] = lastWrongType.value;
    if (todayTopic.value.isNotEmpty) m['topic'] = todayTopic.value;
    if (_adoptedAt != null) {
      m['days'] = '${DateTime.now().difference(_adoptedAt!).inDays + 1}';
    }
    return m;
  }

  String _say(String pool, {String? trigger, String? fallbackId}) {
    final line = dialogues.pick(
      pool,
      _memo,
      trigger: trigger,
      fallbackId: fallbackId,
      intimacy: intimacy.value,
    );
    bubbleText.value = line;
    return line;
  }

  void _toastMsg(String msg) {
    _toast.value = msg;
    Future.delayed(const Duration(seconds: 2), () {
      if (_toast.value == msg) _toast.value = '';
    });
  }

  /// §9.2 领养：命名确认后才扣积分，记 adopt 流水，赠首包鱼干。
  ///
  /// 钱落库成功（chargeAdoption 返回 true）才置 petAdopted 并持久化 ——
  /// 与评审版「先扣费后认主」同一条顺序，只是每一步都 await。
  ///
  /// v37 多宠物：[petId] 缺省为活动宠物（单只时代语义不变）；
  /// 已领养过这只时返回 false（不重复扣费）。价格按宠物定义分流，
  /// 未定义时回落 config.adoptCost。
  Future<bool> adopt(String rawName, {String? petId}) async {
    final pid = petId ?? activePetId.value;
    if (_adoptedIds.contains(pid)) return false;
    final name = rawName.trim();
    final err = namePolicy.validate(name);
    if (err != null) {
      _toastMsg(err);
      return false;
    }
    final cost = adoptCostFor(pid);
    if (!await ledger.chargeAdoption(
      adoptCost: cost,
      welcomeFish: petDefById(pid)?.welcomeFish ?? config.welcomeFish,
      petId: pid,
    )) {
      _toastMsg('还差 ${adoptShortfallFor(pid)} 积分，再复习两天吧');
      return false;
    }
    // 钱落库成功才认主：切到这只（未养过则直接成为当前宠物），
    // 旧宠物的内存态先暂存，切回来不串台。
    if (pid != activePetId.value && petAdopted.value) {
      _snapshot();
    }
    activePetId.value = pid;
    petName.value = name;
    _adoptedAt = DateTime.now();
    petAdopted.value = true;
    _adoptedIds.add(pid);
    adoptedPets.assignAll(_adoptedIds);
    _mems[pid] = _PetMem(
      petId: pid,
      petName: name,
      intimacy: intimacy.value,
      outfitId: outfitId.value,
      ownedOutfits: ownedOutfits.toSet(),
      unlockedSkillIds: unlockedSkillIds.toSet(),
      skillNames: Map.of(skillNames),
      previousNames: {
        for (final e in previousNames.entries) e.key: List.of(e.value),
      },
      lastFeedItem: lastFeedItem.value,
      consecutiveSameFood: consecutiveSameFood.value,
      lastFeedDay: _lastFeedDay,
      lastBonusDay: _lastBonusDay,
      dailyPetCount: dailyPetCount.value,
      fedToday: _fedToday,
      brokenStreak: _brokenStreak,
      adoptedAt: _adoptedAt,
      recentFoods: List.of(_recentFoods),
    );
    await _persist();
    bubbleText.value = dialogues.byId('adopt_3', _memo);
    return true;
  }

  /// 评审壳专用状态注入（不经过 adopt() 命名/支付/认主流程，不写业务流水）。
  /// 与 V1 评审基线保持一致（积分 70 / 鱼干 50），仅用于 URL ?adopted=true 与
  /// 左侧「模拟已领养」按钮；上线前随评审壳一并剥离，默认未领养态零污染。
  void previewAdopted() {
    if (petAdopted.value) return;
    ledger.points.value = 70;
    ledger.fish.value = 50;
    petAdopted.value = true;
    _adoptedAt = DateTime.now();
    // 与真实 adopt() 同一条语义：评审壳的「已领养」也必须进
    // _adoptedIds 快照 —— 否则 hasPet('cat') 为 false、列表卡
    // 仍显示「可领养」，与 petAdopted=true 互相矛盾。
    _adoptedIds.add(activePetId.value);
    adoptedPets.assignAll(_adoptedIds);
    _mems[activePetId.value] = _PetMem(
      petId: activePetId.value,
      petName: petName.value,
      intimacy: intimacy.value,
      outfitId: outfitId.value,
      ownedOutfits: ownedOutfits.toSet(),
      unlockedSkillIds: unlockedSkillIds.toSet(),
      skillNames: Map.of(skillNames),
      previousNames: {
        for (final e in previousNames.entries) e.key: List.of(e.value),
      },
      lastFeedItem: lastFeedItem.value,
      consecutiveSameFood: consecutiveSameFood.value,
      lastFeedDay: _lastFeedDay,
      lastBonusDay: _lastBonusDay,
      dailyPetCount: dailyPetCount.value,
      fedToday: _fedToday,
      brokenStreak: _brokenStreak,
      adoptedAt: _adoptedAt,
      recentFoods: List.of(_recentFoods),
    );
    bubbleText.value = dialogues.byId('adopt_1', _memo);
  }

  // ===== §9.3 日常陪伴 =====

  /// v37 抚摸连击：两次抚摸间隔 < [_patComboWindow] 时算连击，
  /// 连击额外加亲密度（每次 +1，单次连击封顶 [_patComboBonusCap]）。
  /// 每日抚摸上限 10 次的语义不变 —— 连击只加亲密度、不加 dailyPetCount。
  static const Duration _patComboWindow = Duration(seconds: 3);
  static const int _patComboBonusCap = 3;

  DateTime? _lastPatAt;
  int _patComboCount = 0;

  Future<void> pat({DateTime Function()? clock}) async {
    if (!petAdopted.value) return;
    final now = (clock ?? DateTime.now)();
    // 连击判定：与上一次抚摸间隔 < 3s 才算连击。
    if (_lastPatAt != null &&
        now.difference(_lastPatAt!) < _patComboWindow) {
      _patComboCount += 1;
    } else {
      _patComboCount = 0;
    }
    _lastPatAt = now;

    if (dailyPetCount.value < 10) {
      intimacy.value += 1;
      dailyPetCount.value += 1;
      // 连击加成：只加亲密度，不动 dailyPetCount（上限 10 次语义不变）。
      if (_patComboCount > 0 && _patComboCount <= _patComboBonusCap) {
        intimacy.value += 1;
      }
      await _persist();
    }
    _say('daily', trigger: 'pat');
  }

  /// v38 喂食同口味心情加成：连续同款 ≥ [_feedBonusThreshold] 天时，
  /// 再喂同款额外 +1 亲密度（每天至多一次）—— 天天喂同一个口味，
  /// 宠物会记住这份专一。挑剔语义（≥3 天）不变，加成先于挑剔判定。
  static const int _feedBonusThreshold = 2;

  Future<bool> feed({String item = '小鱼干'}) async {
    if (!petAdopted.value) return false;
    if (!await ledger.debitFish(config.feedCost, type: 'feed')) {
      _toastMsg('鱼干不够，去个人信息页换一些？');
      return false;
    }
    lastFeedItem.value = item;
    _fedToday = true;
    _brokenStreak = false;
    // §9.3 挑剔按「连续天数」计：同一天重复喂同一款只记一天。
    // v38：时钟走账本注入的 [_clock]（默认仍是 DateTime.now），
    // 不再就地 DateTime.now() —— 否则测试里拨不动「今天」，
    // 跨日/守卫日语义永远验不到真实路径。
    final today = _dayKey(ledger.clock());
    if (_lastFeedDay != today) {
      _lastFeedDay = today;
      if (_recentFoods.isNotEmpty && _recentFoods.last == item) {
        consecutiveSameFood.value += 1;
      } else {
        consecutiveSameFood.value = 1;
      }
      _recentFoods.add(item);
      if (_recentFoods.length > 3) _recentFoods.removeAt(0);
    }
    await _persist();

    // v38 同口味加成：连续同款达标且「上次加成不是今天」（否则当天
    // 重复喂不再加，每天至多一次），先于挑剔判定 —— 加的是心情，
    // 不是惩罚。加成时主句换成「亲密度+1 反馈」台词（daily_feed_5），
    // 让孩子看见「专一被记住」的直接反馈；未加成走普通喂养句。
    final sameFoodBonus = consecutiveSameFood.value >= _feedBonusThreshold &&
        _lastBonusDay != today;
    if (sameFoodBonus) {
      _lastBonusDay = today;
      intimacy.value += 1;
      await _persist();
      // 加成必出「专一被记住」的反馈：byId 精确取句，不随机。
      bubbleText.value = dialogues.byId('daily_feed_5', _memo);
    } else if (consecutiveSameFood.value >= 3) {
      _say('picky', trigger: 'picky', fallbackId: 'picky_fb');
    } else {
      _say('daily', trigger: 'feed', fallbackId: 'daily_feed_fb');
    }
    return true;
  }

  String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<bool> buyOutfit(OutfitDef outfit) async {
    if (!petAdopted.value) return false;
    if (ownedOutfits.contains(outfit.id)) {
      outfitId.value = outfit.id;
      await _persist();
      return true;
    }
    // §8.5 硬约束：必杀技与装扮扣费只允许 wallet='fish'
    assert(outfit.price > 0);
    if (!await ledger.debitFish(outfit.price, type: 'outfit')) {
      _toastMsg('鱼干不够，先去换一些？');
      return false;
    }
    ownedOutfits.add(outfit.id);
    ownedOutfits.refresh();
    outfitId.value = outfit.id;
    await _persist();
    _toastMsg('换上「${outfit.name}」啦！');
    return true;
  }

  /// §8.2 步 1 解锁（命名由 UI 弹窗在扣费前完成；扣费只扣 fish）
  Future<bool> unlockSkill(SkillDef skill) async {
    if (!petAdopted.value) return false;
    if (kAllSkillsUnlocked) {
      // 临时放开：不扣鱼干、不看 gate，只把 id 记进已学会集合并落盘。
      if (!unlockedSkillIds.contains(skill.id)) {
        unlockedSkillIds.add(skill.id);
        unlockedSkillIds.refresh();
        await _persist();
      }
      return true;
    }
    if (unlockedSkillIds.contains(skill.id)) return true;
    final prereq = gatePrerequisites(skill);
    if (prereq.any((x) => !unlockedSkillIds.contains(x.id))) {
      _toastMsg('先学会前面 ${prereq.length} 招哦');
      return false;
    }
    assert(
      ledger.ledger.where((e) => e.type == 'skill').every((e) => e.wallet == 'fish'),
      '§8.5 断言：必杀技扣费只允许 wallet="fish"',
    );
    if (!await ledger.debitFish(skill.price, type: 'skill')) {
      _toastMsg('鱼干不够，先去换一些？');
      return false;
    }
    unlockedSkillIds.add(skill.id);
    unlockedSkillIds.refresh();
    await _persist();
    bubbleText.value = '「${skillName(skill.id)}」学会啦！点播放看看它怎么出招吧～';
    return true;
  }

  /// §8.6.2 招名：未自定义时返回官方建议名
  String skillName(int id) =>
      skillNames[id] ?? PetCatalogStore.I.skills.firstWhere((s) => s.id == id).name;

  List<String> previousNamesFor(int id) => previousNames[id] ?? const [];

  /// 命名 / 改名：2~8 字、敏感词过滤、previous_names 历史不重复、不收费
  Future<bool> renameSkill(int id, String rawName) async {
    if (!petAdopted.value || !isSkillUnlocked(id)) return false;
    final fixed = skillDefById(id)?.fixed ?? false;
    if (fixed) {
      _toastMsg('首包示范招不能改名哦');
      return false;
    }
    final name = rawName.trim();
    final err = namePolicy.validate(name);
    if (err != null) {
      _toastMsg(err);
      return false;
    }
    if (previousNamesFor(id).contains(name)) {
      _toastMsg('这个名字用过啦，换一个试试吧～');
      return false;
    }
    final old = skillName(id);
    if (old != name) {
      final history = List<String>.of(previousNamesFor(id))..add(old);
      previousNames[id] = history;
      previousNames.refresh();
    }
    skillNames[id] = name;
    skillNames.refresh();
    await _persist();
    bubbleText.value = '以后这招就叫「$name」啦！';
    return true;
  }

  /// §9.4 费曼复述：学生纠正宠物 → 亲密度 +2（数值不变）
  Future<void> correctFeynman() async {
    if (!petAdopted.value) return;
    intimacy.value += 2;
    feynmanOpen.value = false;
    await _persist();
    _say('checkin', trigger: 'checkin_fix', fallbackId: 'checkin_fix');
  }

  /// §9.4 错题复活成功：绷带掉下来啦
  void reviveWrong() {
    if (!petAdopted.value) return;
    _say('wrong', trigger: 'revive', fallbackId: 'wrong_revive_1');
  }

  /// v38 必杀技交互增强：播放完成后宠物对刚才的出招给一句反馈，
  /// 并 +1 亲密度 —— 「练了一招，宠物也跟着高兴」。
  ///
  /// 调用方（skills_page 的播放 onClose）先摆好「演完啦」台词，
  /// 这里只负责加成与追加反馈，不覆盖调用方刚写的 bubbleText。
  /// 未领养时（理论上不会走到，播放页只会在领养后出现）静默跳过。
  Future<void> skillReward({String skillName = ''}) async {
    if (!petAdopted.value) return;
    intimacy.value += 1;
    await _persist();
    final line = dialogues.hasId('skill_reward')
        ? dialogues.byId('skill_reward', {..._memo, 'skill': skillName})
        : (skillName.isEmpty ? '刚才那招，真帅！' : '刚才「$skillName」那招，真帅！');
    bubbleText.value = '${bubbleText.value} $line';
  }

  /// §9.3 定时惦记（本地通知接入点：由现有 push/本地通知通道在复习窗口前调用）。
  /// 无新增通知插件依赖；语气按亲密度分级。
  void checkMissReminder() {
    if (!petAdopted.value) return;
    _say('daily', trigger: 'miss', fallbackId: 'daily_miss_fb');
  }

  /// §9.1 / §9.4 只读事件入口：业务模块广播，宠物模块只做表现层反应。
  /// 未领养直接返回——既有模块完全不知道宠物模块存在。
  void onReadOnlyEvent(PetReadOnlyEvent event) {
    if (!petAdopted.value) return;

    if (event is StudyCompleted) {
      yesterdayStudyMinutes.value = lastStudyMinutes.value;
      lastStudyMinutes.value = event.minutes;
      todayTopic.value = event.topic ?? '';
      // 任务 #6 打卡联动奖励：复习鱼干 = pointsEarned × 系数 / 100。
      // 系数默认 0（现状语义）—— 未下发配置前这一支是静默的；
      // 防重键按 paperId，同一份卷只发一次。
      // 发奖结果只发 toast，不动气泡：复习结算页的气泡正由结算文案
      // （checkin_result）占着，异步回包再 _say 一次会把它盖掉。
      final gain = config.fishForStudy(event.pointsEarned);
      if (gain > 0) {
        final key = ledger.studyKey(event.paperId ?? '');
        unawaited(
          ledger
              .creditFishOnce(
                amount: gain,
                key: key,
                reason: '复习完成奖励',
              )
              .then((ok) {
                if (ok) _toastMsg('复习完成，奖励 $gain 条鱼干！');
              }),
        );
      }
    } else if (event is CheckIn) {
      streakDays.value = event.streakDays;
      _brokenStreak = false;
      // 任务 #6 打卡联动奖励：基础 + 全对加成（一份卷只发一次），
      // 里程碑 {7,14,30} 终身一次。发奖异步落库，气泡同步先说；
      // 结果走 toast，不盖气泡 —— 里程碑/全对分支的气泡正被占用。
      final base = config.fishForCheckIn(allCorrect: event.allCorrect);
      final quizId = event.quizId;
      if (base > 0) {
        unawaited(
          ledger
              .creditFishOnce(
                amount: base,
                key: ledger.checkInKey(quizId),
                reason: '打卡完成奖励',
              )
              .then((ok) {
                if (ok) _toastMsg('打卡奖励 $base 条鱼干到账啦');
              }),
        );
      }
      final milestone = config.fishForMilestone(event.streakDays);
      if (milestone > 0) {
        unawaited(
          ledger
              .creditFishOnce(
                amount: milestone,
                key: ledger.milestoneKey(event.streakDays),
                reason: '连续打卡 ${event.streakDays} 天里程碑奖励',
              )
              .then((ok) {
                if (ok) {
                  _toastMsg('连续打卡 ${event.streakDays} 天，里程碑奖励 $milestone 条鱼干！');
                }
              }),
        );
      }
      // 结算台词按答错题数分三档：全对崇拜赞美 / 错 1-2 提醒细致 /
      // 错 ≥3 批评（判据见 [petCheckinToneOf]）。里程碑的庆祝仍走上面的
      // 鱼干奖励与 toast，不抢这一句按成绩说的话。
      // quizId 决定稳定选句：同一次结算重建不换台词，不同卷之间轮换。
      final tone = petCheckinToneOf(event.wrongCount);
      lastCheckinQuizId.value = quizId ?? '';
      bubbleTone.value = tone;
      final pool = petCheckinToneIdPrefix(tone);
      final pick = (event.quizId?.hashCode ?? event.streakDays).abs() % 4 + 1;
      final id = '${pool}_$pick';
      bubbleText.value = dialogues.hasId(id)
          ? dialogues.byId(id, _memo)
          : dialogues.byId('${pool}_1', _memo);
      // 全对保留费曼复述入口（原有互动，不因换台词丢失）
      feynmanOpen.value = event.allCorrect && event.wrongCount == 0;
    } else if (event is ReadAloudCheckIn) {
      // 朗读打卡不看对错：一律用鼓励语气，从朗读鼓励池取句。
      // 不碰 fish / streakDays —— 朗读有自己的积分口径，不参与打卡鱼干奖励。
      lastCheckinQuizId.value = event.logId;
      bubbleTone.value = PetCheckinTone.praise;
      feynmanOpen.value = false;
      bubbleText.value = _readAloudPraiseLine(event.logId);
    } else if (event is WrongAnswer) {
      lastWrongType.value = event.wrongType;
      _say('wrong', trigger: 'wrong', fallbackId: 'wrong_fb');
    } else if (event is StreakChanged) {
      streakDays.value = event.streakDays;
      _brokenStreak = event.broken;
      if (event.broken) {
        feynmanOpen.value = false;
        bubbleText.value = dialogues.hasId('checkin_broke')
            ? dialogues.byId('checkin_broke', _memo)
            : _say('mood', trigger: 'broke', fallbackId: 'mood_fb');
      }
    }
  }

  /// 朗读鼓励台词：按 logId 稳定选一句（同次记录重建不换句）。
  /// 台词库缺失/旧资产没有该池时回落固定鼓励句，不显示省略号。
  String _readAloudPraiseLine(String logId) {
    var h = 7;
    for (final c in logId.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    final id = 'read_aloud_praise_${h % 4 + 1}';
    if (dialogues.hasId(id)) return dialogues.byId(id, _memo);
    return '朗读打卡完成，真棒！我为你骄傲～';
  }

  void reset() {
    petAdopted.value = false;
    petName.value = '猫玲薇';
    intimacy.value = 0;
    outfitId.value = 'S0';
    ownedOutfits.assignAll({'S0'});
    unlockedSkillIds.assignAll({1});
    skillNames.clear();
    previousNames.clear();
    bubbleText.value = dialogues.byId('adopt_1', const {});
    bubbleTone.value = PetCheckinTone.praise;
    lastCheckinQuizId.value = '';
    showCompanionOverlay.value = true;
    feynmanOpen.value = false;
    dailyPetCount.value = 0;
    lastFeedItem.value = '';
    consecutiveSameFood.value = 0;
    _lastFeedDay = '';
    _lastBonusDay = '';
    lastStudyMinutes.value = 0;
    yesterdayStudyMinutes.value = 0;
    streakDays.value = 3;
    lastWrongType.value = '';
    todayTopic.value = '';
    _recentFoods.clear();
    _brokenStreak = false;
    _fedToday = false;
    _adoptedAt = null;
    _toast.value = '';
    // v37 多宠物复位：全部内存快照与已领养列表回到默认形状。
    // 不默认带 'cat'：复位后就是未领养，列表不该出现「已有」的猫玲薇。
    _adoptedIds.clear();
    _mems.clear();
    adoptedPets.clear();
    activePetId.value = 'cat';
    _loadedSid = null; // 复位后下一次 ensureLoaded 必须重新加载
    _retryNotBefore = null;
    ledger.reset();
    dialogues.resetHistory();
  }
}