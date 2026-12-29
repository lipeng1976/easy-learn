import '../data/pet_asset_store.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../controllers/auth_controller.dart';
import '../data/pet_catalog_store.dart';
import '../data/pet_defs.dart';
import '../domain/pet_controller.dart';
import '../domain/points_ledger.dart';
import '../theme/pet_theme.dart';
import '../widgets/pet_entry_cards.dart';
import '../widgets/pet_exchange_card.dart';
import 'adopt_page.dart';
import 'pet_home_page.dart';

/// 萌宠中心（2026-12-25 从个人信息页独立出来）：「我的」tab 与
/// 「个人信息」并列的单独菜单，路由 `/pet-center`。
///
/// 这一页承担三件事：
/// ① 双币余额一目了然（积分 / 鱼干，读 [PointsLedger] 真值）；
/// ② 萌宠列表 + 领养 —— 积分够就进 [AdoptPage] 命名支付；
/// ③ 已领养后在这里与萌宠互动（入口进 [PetHomePage]：抚摸 / 喂养 /
///    换装 / 必杀技），以及积分兑鱼干（复用 [PetExchangeCard]，
///    兑换规则只有一份实现）。
///
/// 宠物模块的幂等注册（账本 + 事件总线 + 控制器）在本页 `initState`
/// 完成 —— 与原个人信息页 `PetEntryCards` 的注册语义一致；
/// `ensurePetModules` 内部幂等，重复进入不会重复注册。
///
/// ⚠️ 注册时**必须带上当前学生 id**（与 `profile_page.dart` 原来
/// `ensurePetModules(studentId: user.id)` 同一条理由）：注册点拿不到
/// 身份时账本会查在空账号上，孩子进来看到的是复位后的空状态。
class PetCenterPage extends StatefulWidget {
  const PetCenterPage({super.key});

  @override
  State<PetCenterPage> createState() => _PetCenterPageState();
}

class _PetCenterPageState extends State<PetCenterPage> {
  @override
  void initState() {
    super.initState();
    final sid = Get.isRegistered<AuthController>()
        ? Get.find<AuthController>().currentUser.value?.id
        : null;
    ensurePetModules(studentId: sid);
    // 进页即重载账本：余额可能隔着一次冷启动或换账号。失败保持旧值
    // （PointsLedger.reload 内部已兜底），不阻塞首帧。
    unawaited(Get.find<PointsLedger>().reload());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('萌宠')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          _BalanceCards(),
          SizedBox(height: 16),
          _PetListSection(),
          SizedBox(height: 16),
          _ExchangeSection(),
        ],
      ),
    );
  }
}

/// 双币余额卡：积分在前鱼干在后，与宠物主页顶栏同一顺序。
///
/// 余额真值在 [PointsLedger]（积分求和走 point_ledger、鱼干求和走
/// pet_ledger），这里只做展示 —— 不在页面里另存一份数字。
class _BalanceCards extends StatelessWidget {
  const _BalanceCards();

  @override
  Widget build(BuildContext context) {
    final l = Get.find<PointsLedger>();
    return Row(
      children: [
        Expanded(
            child: _balanceCard(Icons.emoji_events_rounded, '积分', l.points,
                PetTheme.accent, '交作业、复习、打卡都能赚')),
        const SizedBox(width: 10),
        Expanded(
            child: _balanceCard(Icons.restaurant_rounded, '鱼干', l.fish,
                PetTheme.fishBlue, '积分兑换而来，喂猫用')),
      ],
    );
  }

  Widget _balanceCard(
    IconData icon,
    String label,
    RxInt valueRx,
    Color color,
    String hint,
  ) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: PetTheme.warmCard(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Text(label,
                    style: const TextStyle(
                        fontSize: PetType.label, color: PetTheme.textSub)),
              ],
            ),
            const SizedBox(height: 6),
            Obx(() => Text('${valueRx.value}',
                style: const TextStyle(
                    fontSize: PetType.screenTitle,
                    fontWeight: FontWeight.w700,
                    color: PetTheme.textMain))),
            const SizedBox(height: 4),
            Text(hint,
                style: const TextStyle(
                    fontSize: PetType.tiny, color: PetTheme.textSub)),
          ],
        ),
      );
}

/// 萌宠列表：遍历 [petDefs] 按状态渲染真实卡片。
///
/// 未领养：每张可领养卡给出领养价与差额，点卡片进 [AdoptPage]；
/// 已领养：顶部出现「我的宠物」卡（当前活动宠物，状态 + 互动入口进
/// [PetHomePage]），列表里该宠物标「已有」；未开放宠物显示「待开放」占位卡。
///
/// v37 多宠物：列表不再硬编码「猫玲薇 / 猫小九 / 星语小兔」三张卡，
/// 而是遍历 [petDefs] —— 新增一只宠物只需在 [petDefs] 加一行，
/// 页面零改动。状态分派判据全部来自 [PetController] 的响应式真值
/// （hasPet / isCurrent / adoptableIds），页面不另存一份。
class _PetListSection extends StatelessWidget {
  const _PetListSection();

  @override
  Widget build(BuildContext context) {
    final c = Get.find<PetController>();
    // ⚠️ 必须包 Obx：切宠物后 activePetId / adoptedPets 变了，列表要立刻换卡。
    // 旧实现直接 build 里读 `.value` 不追踪 —— 点完猫小九回来，列表还是
    // 旧卡（没有猫玲薇卡、旧猫小九卡仍在），必须退出页面再进才刷新。
    return Obx(() {
      final active = c.activePetId.value;
      final adopted = c.adoptedPets.toList();
      // 名字变化（改名/切宠恢复）也要触发重建。
      c.petNameOf(active);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('萌宠列表',
              style: TextStyle(
                  fontSize: PetType.heading,
                  fontWeight: FontWeight.w700,
                  color: PetTheme.textMain)),
          const SizedBox(height: 10),
          // 当前活动宠物置顶（已领养才有）；点它进宠物主页互动。
          if (c.petAdopted.value) ...[
            _adoptedPetCard(c),
            const SizedBox(height: 10),
          ],
          // 其余按 [petDefs] 顺序逐只渲染。
          for (final def in PetCatalogStore.I.pets) ...[
            _petCard(c, def, adopted),
            const SizedBox(height: 10),
          ],
        ],
      );
    });
  }

  /// 列表卡状态分派：当前宠物已被顶部卡取代；未开放显示占位卡；
  /// 已领养显示「已有」卡（点进去互动）；未领养显示可领养卡。
  Widget _petCard(PetController c, PetDef def, List<String> adopted) {
    if (c.petAdopted.value && c.isCurrent(def.id)) {
      return const SizedBox.shrink();
    }
    if (def.locked) {
      return _lockedPetCard(def.name, def.desc);
    }
    if (adopted.contains(def.id)) {
      return _ownedPetCard(c, def);
    }
    return _adoptablePetCard(c, def);
  }

  /// 已领养（当前活动宠物）：我的宠物卡 —— 状态 + 「去互动」入口。
  Widget _adoptedPetCard(PetController c) => GestureDetector(
        onTap: () => Get.to(() => const PetHomePage()),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [PetTheme.entryGradientStart, PetTheme.entryGradientEnd],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(PetRadius.dialog),
            border: Border.all(color: PetTheme.accent.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Image(image: PetAssetImage(
                c.portraitAsset), width: 56, height: 56, fit: BoxFit.contain, errorBuilder: (_, _, _) => const _PetPortraitFallback(size: 56)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Obx(() => Text('我的宠物 · ${c.petName.value}',
                        style: const TextStyle(
                            fontSize: PetType.feature,
                            fontWeight: FontWeight.w700,
                            color: PetTheme.textMain))),
                    const SizedBox(height: 4),
                    Obx(() => Text(
                        '心情 ${_moodText(c.mood)} · 亲密度 ${c.intimacy.value}',
                        style: const TextStyle(
                            fontSize: PetType.label, color: PetTheme.textSub))),
                    const SizedBox(height: 6),
                    const Text('点进去互动：抚摸 · 喂养 · 换装 · 必杀技',
                        style: TextStyle(
                            fontSize: PetType.caption,
                            color: PetTheme.accent,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: PetTheme.accent, size: 22),
            ],
          ),
        ),
      );

  /// 已领养（非当前活动宠物）：点它切到这只并进主页互动。
  Widget _ownedPetCard(PetController c, PetDef def) => GestureDetector(
        onTap: () async {
          // 先切到这只宠物（快照暂存 + 恢复 + 落库），再进主页 ——
          // 主页读的是 controller 的活动宠物，切完进主页即见这只。
          await c.switchPet(def.id);
          Get.to(() => const PetHomePage());
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: PetTheme.cardWhite,
            borderRadius: BorderRadius.circular(PetRadius.dialog),
            border: Border.all(color: PetTheme.accent.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              Image(image: PetAssetImage(
                def.portraitAsset), width: 56, height: 56, fit: BoxFit.contain, errorBuilder: (_, _, _) => const _PetPortraitFallback(size: 56)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 真实宠物名（领养时可自定义，如猫小九→小九），
                    // 与点进去的主页顶栏同源；不能再写死 def.name。
                    Text(c.petNameOf(def.id),
                        style: const TextStyle(
                            fontSize: PetType.feature,
                            fontWeight: FontWeight.w700,
                            color: PetTheme.textMain)),
                    const SizedBox(height: 4),
                    const Text('已有 · 点它切换到这只',
                        style: TextStyle(
                            fontSize: PetType.label, color: PetTheme.textSub)),
                    const SizedBox(height: 6),
                    const Text('点进去互动：抚摸 · 喂养 · 换装 · 必杀技',
                        style: TextStyle(
                            fontSize: PetType.caption,
                            color: PetTheme.accent,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: PetTheme.accent, size: 22),
            ],
          ),
        ),
      );

  /// 可领养卡：领养价与缺口随余额变化；积分够就能领养。
  Widget _adoptablePetCard(PetController c, PetDef def) => GestureDetector(
        onTap: () => Get.to(() => AdoptPage(petId: def.id)),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: PetTheme.cardWhite,
            borderRadius: BorderRadius.circular(PetRadius.dialog),
            border: Border.all(color: PetTheme.dividerWarm),
          ),
          child: Row(
            children: [
              Image(image: PetAssetImage(
                def.portraitAsset), width: 56, height: 56, fit: BoxFit.contain, errorBuilder: (_, _, _) => const _PetPortraitFallback(size: 56)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(def.name,
                        style: const TextStyle(
                            fontSize: PetType.feature,
                            fontWeight: FontWeight.w700,
                            color: PetTheme.textMain)),
                    const SizedBox(height: 4),
                    Text(def.desc,
                        style: const TextStyle(
                            fontSize: PetType.label, color: PetTheme.textSub)),
                    const SizedBox(height: 6),
                    Obx(() {
                      final short = c.adoptShortfallFor(def.id);
                      return Text(
                        '领养价 ${c.adoptCostFor(def.id)} 积分'
                        '${short > 0 ? ' · 还差 $short 积分' : ''}',
                        style: TextStyle(
                            fontSize: PetType.caption,
                            color: short > 0
                                ? PetTheme.textSub
                                : PetTheme.accent,
                            fontWeight: FontWeight.w600),
                      );
                    }),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: PetTheme.accent, size: 22),
            ],
          ),
        ),
      );

  /// 待开放占位卡：只展示，不可点（避免点了没反应）。
  Widget _lockedPetCard(String name, String note) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: PetTheme.cardWhite.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(PetRadius.dialog),
          border: Border.all(color: PetTheme.dividerWarm),
        ),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: PetTheme.disabled.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(PetRadius.card),
              ),
              child: const Icon(Icons.lock_rounded,
                  color: PetTheme.disabled, size: 26),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      style: const TextStyle(
                          fontSize: PetType.feature,
                          fontWeight: FontWeight.w700,
                          color: PetTheme.textSub)),
                  const SizedBox(height: 4),
                  Text(note,
                      style: const TextStyle(
                          fontSize: PetType.label, color: PetTheme.textSub)),
                ],
              ),
            ),
          ],
        ),
      );

  String _moodText(PetMood m) => switch (m) {
        PetMood.happy => '开心',
        PetMood.neutral => '平淡',
        PetMood.sad => '委屈',
      };
}

/// 积分兑鱼干：复用 [PetExchangeCard]（兑换规则只有一份实现）。
/// 未领养时整卡隐藏 —— 鱼干先有猫才有用，与个人信息页的旧卡同一条守卫。
class _ExchangeSection extends StatelessWidget {
  const _ExchangeSection();

  @override
  Widget build(BuildContext context) => const PetExchangeCard();
}

/// 立绘缺失兜底：与 [AdoptPage] 的 `_PortraitFallback` 同一语义。
class _PetPortraitFallback extends StatelessWidget {
  const _PetPortraitFallback({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: PetTheme.accent.withValues(alpha: 0.18),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.pets_rounded, size: size * 0.55, color: PetTheme.accent),
      );
}