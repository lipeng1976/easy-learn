import 'package:get/get.dart';

import '../../controllers/point_controller.dart';
import '../../models/point_model.dart';
import '../config/pet_config.dart';
import '../models/pet_ledger_entry.dart';
import '../models/pet_state.dart';
import '../repositories/pet_repository.dart';

/// §8.0 / §9.1 双币账本的**适配层**（合入主工程后的改造版）。
///
/// 评审工程里的 PointsLedger 自己存一份 points（初始 120）和一份 fish；
/// 合入伴学主工程后两边各归各位：
///
/// · **积分**不再是本服务的私有财产 —— 余额读 [PointController.balanceOf]
///   （直接查库，不吃界面缓存），领养扣费与兑换划出走 [PointController.spend]
///   落进主工程 point_ledger，家长在积分明细里看得到每一笔。
/// · **鱼干**与宠物流水走 pet_ledger 表（[PetRepository]），
///   余额 = fish 流水求和 —— 与「余额不单独存」同一条规矩。
/// · **宠物状态**（亲密度/换装/招名/喂养记忆/当日额度）走 pet_state 表，
///   由 [PetController] 持有；本服务只在跨日时顺手把额度归零。
///
/// 对外暴露的形状（points / fish / ledger / usedToday / exchangePoints /
/// chargeAdoption / debitFish / creditPoints）与评审版一致，
/// 页面层因此几乎零改动 —— 变的只是每一笔数字从哪里来。
class PointsLedger extends GetxService {
  PointsLedger({
    required this._repository,
    required this._studentId,
    DateTime Function()? clock,
    this._isAdopted,
  }) : _clock = clock ?? DateTime.now {
    // _restore 放构造体里：它要在字段全部就位之后才碰 _quotaDateKey。
    _restore();
  }

  final PetRepository _repository;
  final String Function() _studentId;
  final DateTime Function() _clock;

  /// v38：对外暴露「现在几点」的**唯一真值来源**。
  ///
  /// [PetController.feed] 的「今天」必须与账本的额度日同源 —— 否则
  /// 账本按注入时钟跨日归零、控制器按系统时钟算连续天数，两边永远
  /// 对不上（测试里拨不动「今天」，守卫日语义验不到真实路径）。
  DateTime clock() => _clock();

  /// 未领养时额度展示用：adopt() 会在置 petAdopted 之前先查额度，
  /// 没有这个回调就会把「未领养」误报成「已换满」。
  final bool Function()? _isAdopted;

  /// 活动宠物（当前正在养的那只）的判定。v37 多宠物：本服务不注入
  /// controller（controller 持有本服务，反向注入会成环），而是经
  /// [queryActivePetState] 走「领养时间最早的那行」确定性选取 ——
  /// 与 [PetController] 的 [PetController.activePetId] 同一条语义，
  /// 单只宠物时两路选取结果恒等（老库只有一行）。
  PetState? _activeCache;

  /// 活动宠物状态（跨日额度重置 / reload / exchangePoints 的读点）。
  /// 没有行时返回 null —— 与 queryPetState「没有行 = 未领养」同义。
  Future<PetState?> queryActivePetState(String sid) async {
    if (_activeCache?.studentId == sid) return _activeCache;
    final all = await _repository.queryAllPetStates(sid);
    final active = selectActivePetState(all);
    if (active != null) _activeCache = active;
    return active;
  }

  /// 从全部宠物行里确定性选出「活动宠物」：
  /// adoptedAt 最早的优先，同一时刻（或都为空）按 petId 字典序。
  /// 与 v37 之前「单行即当前」语义兼容：只有一行时结果恒等。
  static PetState? selectActivePetState(List<PetState> states) {
    if (states.isEmpty) return null;
    final sorted = [...states]
      ..sort((a, b) {
        final ta = DateTime.tryParse(a.adoptedAt);
        final tb = DateTime.tryParse(b.adoptedAt);
        if (ta != null && tb != null) {
          final c = ta.compareTo(tb);
          if (c != 0) return c;
        }
        return a.petId.compareTo(b.petId);
      });
    return sorted.first;
  }

  PointController get _points => PointController.to;

  /// 运营可配置项（家长端/远程配置下发；此处只提供默认兜底）
  final configRx = PetConfig.defaults.obs;
  PetConfig get config => configRx.value;

  final points = 0.obs;
  final fish = 0.obs;
  final RxList<PetLedgerEntry> ledger = <PetLedgerEntry>[].obs;

  /// 当日已从积分划出用于兑换的点数（自然日 00:00 重置）
  final dailyQuotaUsed = 0.obs;
  String _quotaDateKey = '';

  final _toast = ''.obs;
  String get toast => _toast.value;

  void _toastMsg(String msg) {
    _toast.value = msg;
    Future.delayed(const Duration(seconds: 2), () {
      if (_toast.value == msg) _toast.value = '';
    });
  }

  String dateKey(DateTime dt) => '${dt.year}-${dt.month}-${dt.day}';

  /// 跨日首次访问即重置（本地时区 00:00）。
  ///
  /// 额度记在 pet_state 行上（dailyQuotaDate / dailyQuotaUsed），
  /// 跨日时把行上的额度归零并写回 —— 不依赖流水表的历史完整性。
  Future<void> _ensureToday() async {
    final key = dateKey(_clock());
    if (_quotaDateKey == key) return;
    _quotaDateKey = key;
    dailyQuotaUsed.value = 0;
    final sid = _studentId();
    if (sid.isEmpty || !(_isAdopted?.call() ?? true)) return;
    final state = await queryActivePetState(sid);
    if (state == null) return;
    if (state.dailyQuotaDate == key && state.dailyQuotaUsed == 0) return;
    await _repository.savePetState(
      state.copyWith(dailyQuotaDate: key, dailyQuotaUsed: 0),
    );
  }

  /// 从库里重载全部钱包状态。
  ///
  /// 真值顺序：积分余额来自 point_ledger 求和（PointController），
  /// 鱼干与宠物流水来自 pet_ledger / pet_state。任何一步失败都如实
  /// 保持当前值 —— 账本读不到时显示旧数字好过显示 0 吓到孩子。
  Future<void> reload() async {
    final sid = _studentId();
    try {
      points.value = sid.isEmpty ? 0 : await _points.balanceOf(sid);
    } catch (_) {
      // 积分账本还没就绪（例如冷启动时序），保持现值。
    }
    try {
      await _ensureToday();
      if (sid.isEmpty) {
        fish.value = 0;
        ledger.clear();
        return;
      }
      final rows = await _repository.queryPetLedger(sid);
      ledger.assignAll(rows);
      fish.value = rows
          .where((e) => e.wallet == 'fish')
          .fold(0, (sum, e) => sum + e.amount);
      final state = await queryActivePetState(sid);
      // v38：行上的额度按「行日期 == 今天」判定 —— 与 [_ensureToday]
      // 的「跨日即归零」同源。[PointsLedger._restore] 在构造体里就把
      // _quotaDateKey 摆成今天，[reload] 里的 [_ensureToday] 会因键相等
      // 早退（跨日归零的持久化分支走不到），若这里直接读行上旧值，
      // 「昨天换满 200 → 今天冷启动」会把昨天的额度读回来，
      // 孩子看见「今天还没换就换满了」。行日期不是今天 → 视为 0。
      final quotaToday =
          state != null && state.dailyQuotaDate == dateKey(_clock());
      dailyQuotaUsed.value = (state == null || !quotaToday)
          ? 0
          : state.dailyQuotaUsed;
      _quotaDateKey = dateKey(_clock());
      // 任务 #6：流水入库后立即按 kRewardPrefix 对账 _rewardKeys，
      // 冷启动后的发奖防重从此有真值可依。放在最后 ——
      // 它失败也只影响防重，不该连累上面已读到的真值被吞掉。
      await _syncRewardKeys(sid);
    } catch (_) {
      // 同上：读失败不阻塞启动，页面显示的仍是上一次的真值。
    }
  }

  /// 读取当日已用额度（触发跨日检查）
  int get usedToday => dailyQuotaUsed.value;

  /// 当日剩余可划出的积分额度
  int get remainingDailyQuota =>
      (config.dailyExchangeLimit - dailyQuotaUsed.value).clamp(0, 1 << 30);

  /// §8.0 积分 → 鱼干兑换（10 的整数倍、只进不退、按积分封顶）。
  ///
  /// 积分那一笔经 [PointController.spend] 落进主工程账本
  /// （防重键 pet-exchange-<时刻微秒>：一次兑换就是一次独立事件，
  /// 合用同一个键会把第二次点按成「重复」—— 与行为扣分同一条理由）；
  /// 鱼干那一笔写 pet_ledger，rate 快照当时的比例。
  Future<bool> exchangePoints(int amount) async {
    await _ensureToday();
    final cfg = config;
    if (amount <= 0 || amount % cfg.exchangeStep != 0) {
      _toastMsg('请输入 ${cfg.exchangeStep} 的整数倍');
      return false;
    }
    final sid = _studentId();
    if (sid.isEmpty) {
      _toastMsg('还没有学生身份，先登录吧');
      return false;
    }
    if (amount > points.value) {
      _toastMsg('积分不够啦，再复习两天吧');
      return false;
    }
    if (dailyQuotaUsed.value + amount > cfg.dailyExchangeLimit) {
      _toastMsg('今天已经换满 ${cfg.dailyExchangeLimit} 积分啦，明天再来换～');
      return false;
    }
    final gain = cfg.fishFor(amount);
    final now = _clock();
    final nowIso = now.toIso8601String();

    // 先落积分那一笔：它是「划出」的真相，鱼干没入库时它也已经记上了。
    final outcome = await _points.spend(
      action: PointAction.petExchange,
      studentId: sid,
      points: amount,
      reason: '积分兑鱼干（$amount 积分 → $gain 鱼干）',
      idempotencyKey: 'pet-exchange-${now.microsecondsSinceEpoch}',
      refType: 'pet',
    );
    if (!outcome.isGranted) {
      // duplicated 理论上到不了这里（键带微秒），但如实处理：
      // 没划出去就不给鱼干，两边永远对得上。
      _toastMsg('这笔兑换没有记上，再试一次吧');
      return false;
    }

    final rows = [
      PetLedgerEntry(
        id: 'pe_${now.microsecondsSinceEpoch}_p',
        studentId: sid,
        type: 'exchange',
        wallet: 'points',
        amount: -amount,
        fromWallet: 'points',
        dailyQuotaUsed: dailyQuotaUsed.value + amount,
        createdAt: nowIso,
      ),
      PetLedgerEntry(
        id: 'pe_${now.microsecondsSinceEpoch}_f',
        studentId: sid,
        type: 'exchange',
        wallet: 'fish',
        amount: gain,
        fromWallet: 'points',
        toWallet: 'fish',
        rate: cfg.exchangeRate,
        dailyQuotaUsed: dailyQuotaUsed.value + amount,
        createdAt: nowIso,
      ),
    ];
    for (final row in rows) {
      await _repository.insertPetLedger(row);
    }
    ledger.assignAll(await _repository.queryPetLedger(sid));
    fish.value = rows.where((e) => e.wallet == 'fish').fold(
          fish.value,
          (sum, e) => sum + e.amount,
        );
    points.value -= amount;
    dailyQuotaUsed.value += amount;
    final state = await queryActivePetState(sid);
    if (state != null) {
      await _repository.savePetState(
        state.copyWith(
          dailyQuotaDate: dateKey(now),
          dailyQuotaUsed: dailyQuotaUsed.value,
        ),
      );
    }
    _toastMsg('换到了 $gain 条鱼干！');
    return true;
  }

  /// 业务侧照常结算获得积分（不改宠物侧鱼干）。
  ///
  /// 主工程里积分本来就归 PointController 管，这个方法只剩一个用途：
  /// 让评审版「打卡发分 → 宠物侧余额刷新」的接线保持同名。
  Future<void> creditPoints(int amount) async {
    if (amount <= 0) return;
    await reload();
  }

  /// §9.2 领养扣积分 + 首包赠鱼干（命名确认后才调用）。
  ///
  /// 与评审版的差别：积分那一笔走主工程账本（[PointAction.petAdoption]），
  /// 家长在积分明细里看得到「领养萌宠」这笔支出；鱼干赠礼写 pet_ledger。
  ///
  /// [petId] 为要领养的那只宠物 id（v37 多宠物）；为 null 时保持旧语义
  /// （防重键不带宠物 id，供单只领养的旧测试与兼容路径）。
  Future<bool> chargeAdoption({
    required int adoptCost,
    required int welcomeFish,
    String? petId,
  }) async {
    final sid = _studentId();
    if (sid.isEmpty) return false;
    if (adoptCost > points.value) return false;
    final now = _clock();
    final nowIso = now.toIso8601String();

    if (adoptCost > 0) {
      // 一次领养就是一次独立事件；防重键带微秒，重按不会把第二只
      // 猫按成「重复」。v37 起键里再带上宠物 id：多只宠物各自成行，
      // 同一只重复领养的判定也按宠物 id 分流（v37 预留注释兑现处）。
      final keyPet = petId == null ? '' : '$petId-';
      final outcome = await _points.spend(
        action: PointAction.petAdoption,
        studentId: sid,
        points: adoptCost,
        reason: '领养萌宠「${_adoptedNameHint()}」',
        idempotencyKey: 'pet-adopt-$keyPet${now.microsecondsSinceEpoch}',
        refType: 'pet',
      );
      if (!outcome.isGranted) return false;
      points.value -= adoptCost;
      await _appendEntry(
        PetLedgerEntry(
          id: 'pa_${now.microsecondsSinceEpoch}_p',
          studentId: sid,
          type: 'adopt',
          wallet: 'points',
          amount: -adoptCost,
          fromWallet: 'points',
          dailyQuotaUsed: dailyQuotaUsed.value,
          createdAt: nowIso,
        ),
      );
    }

    if (welcomeFish > 0) {
      await _appendEntry(
        PetLedgerEntry(
          id: 'pw_${now.microsecondsSinceEpoch}',
          studentId: sid,
          type: 'welcome',
          wallet: 'fish',
          amount: welcomeFish,
          toWallet: 'fish',
          dailyQuotaUsed: dailyQuotaUsed.value,
          createdAt: nowIso,
        ),
      );
      fish.value += welcomeFish;
    }
    return true;
  }

  String _adoptedNameHint() {
    // 命名在 adopt() 里已校验通过才会走到这里；取不到就少写一个名字，
    // 不影响扣费本身。
    return _adoptedNameHintFn?.call() ?? '小猫';
  }

  /// 由 PetController 注入：领养流水的 reason 里带上宠物名。
  String Function()? _adoptedNameHintFn;

  // ===== 任务 #6 打卡联动奖励：宠物侧发鱼干 =====
  //
  // 积分那一笔（checkinCompleted / reviewPaper 等）由业务侧 PointController
  // 结算，宠物侧不碰；这里只发**鱼干**这一笔 —— type='reward'、
  // wallet='fish'，落 pet_ledger，与喂养/换装/学招的流水同表同规矩。

  /// 发一笔鱼干奖励。
  ///
  /// [amount] 必须 > 0；[reason] 里写清来源（打卡/复习/里程碑），
  /// 家长在鱼干明细里看得到每一笔的出处。
  /// 流水落库失败时 [fish] 不动 —— 两边永远对得上。
  ///
  /// 无防重键语义：同一微秒内两次调用也必须各记一笔 ——
  /// 主键用单调递增计数器（[_uniqueSeq]）而不是裸时钟微秒，
  /// 否则高频连续发奖（打卡事件同帧到达）会撞主键被误判成重复。
  Future<bool> creditFish(int amount, {required String reason}) async {
    if (amount <= 0) return false;
    final sid = _studentId();
    if (sid.isEmpty) return false;
    final now = _clock();
    final entry = PetLedgerEntry(
      id: 'pr_${now.microsecondsSinceEpoch}_${_uniqueSeq++}',
      studentId: sid,
      type: 'reward',
      wallet: 'fish',
      amount: amount,
      toWallet: 'fish',
      dailyQuotaUsed: dailyQuotaUsed.value,
      createdAt: now.toIso8601String(),
    );
    final inserted = await _appendEntry(entry);
    if (!inserted) return false;
    fish.value += amount;
    return true;
  }

  /// creditFish 的主键后缀计数器：全局单调递增，与微秒时间戳拼成
  /// 永不重复的流水主键（见 [creditFish] 注释）。
  static int _uniqueSeq = 0;

  /// 已发放奖励的幂等键集合（防重键判据见 [creditFishOnce]）。
  final _rewardKeys = <String>{};

  /// 防重键前缀：流水主键 id = '$kRewardPrefix$key'。
  static const String kRewardPrefix = 'r_';

  /// 打卡联动奖励：[reason] 已算好时按 [key] 幂等发一笔鱼干。
  ///
  /// 与 [creditFish] 的区别只在防重：流水主键 id 直接承载幂等键
  /// （`'r_$key'`），同一事件第二次到达 → insert 撞主键安静跳过 →
  /// 返回 false。**流水表本身就是幂等真值** —— 内存集合只是它的
  /// 热缓存（[_rewardKeys]），冷启动后由 [_rewardKeys] 对账重建，
  /// 重启后照样防得住重发。
  ///
  /// [key] 为空表示「这个事件没有确定性 id」（例如测试里手发的
  /// CheckIn 不带 quizId）—— 此时幂等键 `'r_'` 全表只有一行，
  /// 会吞掉每一次打卡。降级成 [creditFish]：每次事件都发，
  /// 与「无防重键」的语义一致。
  ///
  /// 与主工程积分侧 `checkinKey`/`checkinCorrectKey` 同一思路，
  /// 只是落点不同：积分在 point_ledger，鱼干在 pet_ledger，两张表
  /// 各记各的钱包。
  Future<bool> creditFishOnce({
    required int amount,
    required String key,
    required String reason,
  }) async {
    if (amount <= 0) return false;
    final sid = _studentId();
    if (sid.isEmpty) return false;
    if (key.isEmpty) return creditFish(amount, reason: reason);
    if (_rewardKeys.contains(key)) return false;
    final now = _clock();
    final inserted = await _appendEntry(
      PetLedgerEntry(
        id: '$kRewardPrefix$key',
        studentId: sid,
        type: 'reward',
        wallet: 'fish',
        amount: amount,
        toWallet: 'fish',
        dailyQuotaUsed: dailyQuotaUsed.value,
        createdAt: now.toIso8601String(),
      ),
    );
    if (!inserted) return false;
    _rewardKeys.add(key);
    fish.value += amount;
    return true;
  }

  /// 冷启动对账：把流水表里已有的奖励流水按同一规则（`'$kRewardPrefix$…'`）
  /// 剥进 [_rewardKeys]。只增不删 —— 流水是历史事实，键只会在里面出现一次。
  ///
  /// 由 [reload] 在流水入库后自动调用（不另设公开入口：
  /// 「读流水」与「对账」是同一份真值的两半，拆开只会有一边忘了跑）。
  Future<void> _syncRewardKeys(String sid) async {
    try {
      for (final e in await _repository.queryPetLedger(sid)) {
        if (e.type == 'reward' && e.id.startsWith(kRewardPrefix)) {
          _rewardKeys.add(e.id.substring(kRewardPrefix.length));
        }
      }
    } catch (_) {
      // 对账失败不阻塞启动：内存防重照旧生效，重启前重复发奖的窗口
      // 与「账本读不到」是同一个 —— 如实保持现状。
    }
  }

  /// 里程碑防重键（与 [creditFishOnce] 配套；由 PetController 拼装）。
  String milestoneKey(int streakDays) => 'pet-milestone-$streakDays';

  /// 复习奖励防重键：一份卷只发一次（[paperId] 唯一）。
  String studyKey(String paperId) => 'pet-study-$paperId';

  /// 打卡基础/全对奖励防重键：同一份卷只发一次（[quizId] 唯一，
  /// 与主工程积分侧 `checkinKey` 的口径一致 —— 每次出题都是新 id）。
  String checkInKey(String? quizId) => quizId == null || quizId.isEmpty
      ? ''
      : 'pet-checkin-$quizId';

  /// §8.5 硬约束：必杀技 / 装扮 / 喂养只能扣 wallet='fish'。
  ///
  /// 评审版靠 assert 盯这条规矩；合入主工程后流水要落库，
  /// assert 在 release 下不生效，所以改成运行期判据：
  /// type 是 skill / outfit 时，本笔 wallet 必须是 fish，否则直接拒绝。
  Future<bool> debitFish(int amount, {required String type}) async {
    if (type == 'skill' || type == 'outfit') {
      // 这两类扣费永远只动鱼干钱包，调用方传错钱包就直接拒。
      if (_pendingWallet != null && _pendingWallet != 'fish') return false;
    }
    if (fish.value < amount) return false;
    final sid = _studentId();
    if (sid.isEmpty) return false;
    final now = _clock();
    await _appendEntry(
      PetLedgerEntry(
        id: 'pf_${now.microsecondsSinceEpoch}',
        studentId: sid,
        type: type,
        wallet: 'fish',
        amount: -amount,
        fromWallet: 'fish',
        dailyQuotaUsed: dailyQuotaUsed.value,
        createdAt: now.toIso8601String(),
      ),
    );
    fish.value -= amount;
    return true;
  }

  /// 正在写的钱包（给 debitFish 的运行期判据用；null = 未在校验中）。
  String? _pendingWallet;

  Future<bool> _appendEntry(PetLedgerEntry entry) async {
    final inserted = await _repository.insertPetLedger(entry);
    if (inserted) ledger.add(entry);
    return inserted;
  }

  void reset() {
    points.value = 0;
    fish.value = 0;
    ledger.clear();
    dailyQuotaUsed.value = 0;
    _quotaDateKey = dateKey(_clock());
    _toast.value = '';
    // 防重键是流水的热缓存：流水清空了，键也得跟着清空，
    // 否则下一个用例带着上一轮的键，发奖会被误判成「已发过」。
    _rewardKeys.clear();
  }

  /// 由 PetController 在构造后注入（避免循环依赖：controller 持有 ledger）。
  set adoptedNameHint(String Function()? fn) => _adoptedNameHintFn = fn;

  void _restore() {
    // 冷启动先按「未领养」的默认基线摆好形状；
    // PetController.init() 会调 reload() 从库里取真值。
    _quotaDateKey = dateKey(_clock());
  }
}