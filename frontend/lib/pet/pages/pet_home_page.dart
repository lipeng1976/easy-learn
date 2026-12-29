import '../data/pet_asset_store.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/auth_controller.dart';
import '../data/skills.dart';
import '../domain/pet_controller.dart';
import '../domain/points_ledger.dart';
import '../theme/pet_theme.dart';
import '../widgets/pet_avatar.dart';
import 'skills_page.dart';

/// V2-004 / §9.3 食物清单：换口味是「连喂同款会挑剔」的解法入口。
const List<({String name, IconData icon, String note})> _foodOptions = [
  (name: '小鱼干', icon: Icons.set_meal_rounded, note: '经典口味 · 每天都爱吃'),
  (name: '鲜鱼罐头', icon: Icons.inventory_2_rounded, note: '香喷喷，换个口味'),
  (name: '冻干肉粒', icon: Icons.grain_rounded, note: '脆脆的，偶尔解馋'),
  (name: '温热猫饭', icon: Icons.rice_bowl_rounded, note: '暖乎乎的一餐'),
];

/// §3 第一个画面——「宠物主页」（MVP 单页），自上而下五区：
/// ① 顶栏 ② 舞台区 ③ 状态条 ④ 互动区 ⑤ 换装托盘。
/// 立绘是绝对视觉中心；所有按钮 ≥56dp；无负反馈。
///
/// 合入主工程的改造（与评审版的差异）：
/// · [PetController.pat] / [PetController.feed] / [PetController.buyOutfit]
///   已异步化（落库成功才置状态），调用处相应 await / unawaited。
///   抚摸的爱心动画不等落库 —— 孩子点下去必须立刻看到反馈，
///   持久化慢一点无妨；喂养要等落库成功才撒爱心，
///   鱼干没扣成功就撒爱心等于撒谎。
/// · AppNav 换成 GetX 原生导航（`Get.to` / `Get.back`）。
class PetHomePage extends StatefulWidget {
  const PetHomePage({super.key});

  @override
  State<PetHomePage> createState() => _PetHomePageState();
}

class _PetHomePageState extends State<PetHomePage>
    with SingleTickerProviderStateMixin {
  final c = Get.find<PetController>();
  final l = Get.find<PointsLedger>();
  final trayOpen = false.obs;
  final patting = false.obs;
  final hearts = <int>[].obs;
  late final AnimationController _breath;

  @override
  void initState() {
    super.initState();
    // §3.4-1 待机呼吸浮动：上下 2% 幅度，2s 循环
    _breath = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2000))
      ..repeat(reverse: true);
    // §9.3 定时惦记接入点：老用户回到主页且今日未复习时按亲密度分档问候；
    // 真机本地通知通道触发时可复用 PetController.checkMissReminder()
    if (c.petAdopted.value && c.intimacy.value > 0 && c.lastStudyMinutes.value == 0) {
      c.checkMissReminder();
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  void _pat() {
    // 落库不等：爱心动画立即播，_persist 在后台完成。
    unawaited(c.pat());
    patting.value = true;
    Future.delayed(const Duration(milliseconds: 260), () => patting.value = false);
    final id = DateTime.now().microsecondsSinceEpoch;
    hearts.add(id);
    Future.delayed(const Duration(milliseconds: 900), () => hearts.remove(id));
  }

  /// §9.3 喂养：先选食物，再由 PetController 统一扣鱼干、更新记忆槽与挑剔状态。
  Future<void> _feed() async {
    final item = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _foodSheet(sheetContext),
    );
    if (item == null) return;
    // 落库成功才撒爱心：鱼干没扣成功就飘爱心等于撒谎。
    if (!await c.feed(item: item)) return; // 鱼干不足由 controller 统一 toast
    final id = DateTime.now().microsecondsSinceEpoch;
    hearts.add(id);
    Future.delayed(const Duration(milliseconds: 900), () => hearts.remove(id));
  }

  /// 换装/穿上：已拥有直接换，未拥有扣鱼干购买。落库异步，成功后 controller 自 toast。
  Future<void> _buyOutfit(OutfitDef o) async {
    await c.buyOutfit(o);
  }

  Widget _foodSheet(BuildContext sheetContext) => Container(
        decoration: const BoxDecoration(
          color: PetTheme.cardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(PetRadius.tray)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('今天喂什么？',
                style: TextStyle(
                    fontSize: PetType.title,
                    fontWeight: FontWeight.w700,
                    color: PetTheme.textMain)),
            const SizedBox(height: 6),
            Obx(() => Text(
                  '鱼干 ${l.fish.value} · 每次消耗 ${c.config.feedCost} 鱼干'
                  '${c.consecutiveSameFood.value > 0 ? ' · 已连续 ${c.consecutiveSameFood.value} 天同款' : ''}',
                  style: const TextStyle(fontSize: PetType.label, color: PetTheme.textSub))),
            const SizedBox(height: 8),
            for (final f in _foodOptions)
              Material(
                color: Colors.transparent,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(f.icon, color: PetTheme.accent),
                  title: Text(f.name,
                      style: const TextStyle(
                          fontSize: PetType.strong,
                          fontWeight: FontWeight.w600,
                          color: PetTheme.textMain)),
                  subtitle: Text(f.note,
                      style: const TextStyle(fontSize: PetType.caption, color: PetTheme.textSub)),
                  onTap: () => Navigator.of(sheetContext).pop(f.name),
                ),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: PetTheme.pageGradient()),
        child: SafeArea(
          child: Obx(() {
            // BUG-002：Obx builder 顶层直接读取所有响应式变量，不藏在延迟回调中
            final showTray = trayOpen.value &&
                outfitsForPet(c.activePetId.value).length > 1;
            final toast = c.toast;
            return Stack(
              children: [
                Column(
                  children: [
                    _topBar(),
                    Expanded(flex: 42, child: _stage()),
                    Expanded(flex: 10, child: _statusBar()),
                    Expanded(flex: 25, child: _actions()),
                    if (showTray) _outfitTray(),
                  ],
                ),
                if (toast.isNotEmpty)
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 90,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: PetTheme.textMain.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(PetRadius.card),
                      ),
                      child: Text(toast,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: PetType.label, color: Colors.white)),
                    ),
                  ),
              ],
            );
          }),
        ),
      ),
    );
  }

  /// ① 顶栏（高 ~8%）：返回 · 宠物名 · 积分/鱼干双币，积分在前鱼干在后
  Widget _topBar() => Obx(() {
        final petName = c.petName.value;
        final points = l.points.value;
        final fish = l.fish.value;
        return Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: PetTheme.bgTop.withValues(alpha: 0.9),
            border: Border(bottom: BorderSide(color: PetTheme.accent.withValues(alpha: 0.18))),
          ),
          child: Row(
            children: [
              IconButton(
                // 正常链路（个人信息页 → 宠物主页）直接弹回来处；
                // 若主页恰好是栈底，退回学生首页，避免返回键点了没反应。
                onPressed: () {
                  if (Get.key.currentState?.canPop() ?? false) {
                    Get.back();
                    return;
                  }
                  if (!Get.isRegistered<AuthController>()) return;
                  final role =
                      Get.find<AuthController>().currentUser.value?.role;
                  if (role == null) return;
                  Get.offAllNamed(role == 'student' ? '/student-home' : '/profile');
                },
                icon: const Icon(Icons.arrow_back_ios_new_rounded,
                    size: 19, color: PetTheme.textMain),
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(petName,
                        style: const TextStyle(
                            fontSize: PetType.title, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
                    const SizedBox(width: 6),
                    _moodDot(),
                  ],
                ),
              ),
              _coin(Icons.emoji_events_rounded, '$points', PetTheme.accent),
              const SizedBox(width: 6),
              _coin(Icons.restaurant_rounded, '$fish', PetTheme.fishBlue),
            ],
          ),
        );
      });

  Widget _moodDot() => Obx(() {
        final color = switch (c.mood) {
          PetMood.happy => PetTheme.moodRed,
          PetMood.neutral => PetTheme.accent,
          PetMood.sad => PetTheme.sadMood,
        };
        return Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
      });

  Widget _coin(IconData icon, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(PetRadius.card),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 3),
          Text(_shortNum(value),
              style: const TextStyle(fontSize: PetType.label, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
        ]),
      );

  String _shortNum(String s) {
    final n = int.tryParse(s);
    if (n == null || n < 10000) return s;
    return '${(n / 10000).toStringAsFixed(1)}万';
  }

  /// ② 舞台区（高 ~42%）：状态气泡 + 地台柔光 + 呼吸立绘 + 部落纹样肌理
  Widget _stage() => Stack(
        children: [
          // 极淡部落纹样/云朵装饰，透明度 ≤8%
          Positioned(
            left: -30,
            top: 30,
            child: _decorCircle(90, PetTheme.accent.withValues(alpha: 0.06)),
          ),
          Positioned(
            right: -20,
            top: 90,
            child: _decorCircle(70, PetTheme.accent.withValues(alpha: 0.05)),
          ),
          Positioned(
            left: 18,
            top: 10,
            child: _bubble(),
          ),
          // 地台柔光：#FFFFFF 30% 椭圆模糊
          Positioned(
            bottom: 14,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 195,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.42),
                  boxShadow: [
                    BoxShadow(color: Colors.white.withValues(alpha: 0.35), blurRadius: 14, spreadRadius: 4)
                  ],
                ),
              ),
            ),
          ),
          // 立绘：显示宽约屏宽 70%，占舞台区 ≥70% 高度
          // A 方案「拆件绑骨」原型：基础立绘交给 PetAvatar 分层驱动
          // （眨眼 / 耳朵微颤 / 飘带摆动 / 按部位点触反应）；
          // 冰形态、难过、换装等其他立绘仍走整图，外观与改造前一致。
          Positioned.fill(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: AnimatedBuilder(
                animation: _breath,
                builder: (_, _) {
                  final dy = -6 * _breath.value;
                  // Obx 必须直接读取 observable；不能把读取藏在 AnimatedBuilder 之外
                  return Obx(() {
                    final scale = patting.value ? 1.04 : 1.0;
                    final rot = patting.value ? 0.035 : 0.0;
                    final asset = c.portraitAsset;
                    return Transform(
                      transform: Matrix4.identity()
                        ..translateByDouble(0.0, dy, 0.0, 1.0)
                        ..rotateZ(rot)
                        ..scaleByDouble(scale, scale, scale, 1.0),
                      alignment: Alignment.bottomCenter,
                      child: PetAvatar(
                        asset: asset,
                        size: 300,
                        onInteract: (_) => _pat(),
                        // 资产缺失兜底（任务 #39）：立绘是本页视觉中心，
                        // 不能白屏，回落柔光圆台 + 爪印占位
                        fallbackBuilder: (_) => Container(
                          width: 300,
                          height: 300,
                          decoration: BoxDecoration(
                            color: PetTheme.accent.withValues(alpha: 0.18),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.pets_rounded,
                              size: 150, color: PetTheme.accent),
                        ),
                      ),
                    );
                  });
                },
              ),
            ),
          ),
          // §3.4-2 爱心粒子
          Obx(() => Stack(
                children: hearts.map((id) => Positioned(
                  right: 78 + (id % 40),
                  bottom: 120,
                  child: _FloatingHeart(id: id),
                )).toList(),
              )),
        ],
      );

  Widget _decorCircle(double size, Color color) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      );

  Widget _bubble() => Obx(() => Container(
        constraints: const BoxConstraints(maxWidth: 240),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(PetRadius.card),
          border: Border.all(color: PetTheme.accent.withValues(alpha: 0.22)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(c.bubbleText.value,
                style: const TextStyle(
                    fontSize: PetType.label,
                    fontFamily: PetTheme.bubbleFont,
                    color: PetTheme.textMain,
                    height: 1.45)),
            // 小三角指向宠物
            Align(
              alignment: Alignment.centerRight,
              child: CustomPaint(
                painter: _TrianglePainter(PetTheme.accent.withValues(alpha: 0.22)),
                size: const Size(12, 7),
              ),
            ),
          ],
        ),
      ));

  /// ③ 状态条（高 ~10%）：心情条（读真实状态）· 亲密度条（满值封顶不归零）
  Widget _statusBar() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
                child: Obx(() => _bar(Icons.favorite_rounded, '心情',
                    c.moodValue, PetTheme.moodRed))),
            const SizedBox(width: 14),
            Expanded(
                child: Obx(() => _bar(Icons.star_rounded, '亲密度',
                    c.intimacyProgress, PetTheme.intimacyPink))),
          ],
        ),
      );

  Widget _bar(IconData icon, String label, double value, Color color) => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(fontSize: PetType.caption, color: PetTheme.textSub)),
          ]),
          const SizedBox(height: 6),
          Container(
            height: 8,
            decoration: BoxDecoration(
              color: PetTheme.textMain.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(PetRadius.bar),
            ),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0.0, 1.0),
              child: Container(
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(PetRadius.bar)),
              ),
            ),
          ),
        ],
      );

  /// ④ 互动区（高 ~25%）：喂养 / 换装 / 必杀技（替换原置灰「玩耍」）
  Widget _actions() => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _roundAction(Icons.restaurant_rounded, '喂养', PetTheme.accent, _feed),
              // 服饰是可选能力（2026-12-27 拍板）：没有可换套装的宠物不露入口，
              // 新增宠物无需为它配服饰图。
              Obx(() => outfitsForPet(c.activePetId.value).length > 1
                  ? _roundAction(Icons.checkroom_rounded, '换装', PetTheme.accent, () {
                      trayOpen.value = !trayOpen.value;
                    })
                  : const SizedBox.shrink()),
              _roundAction(Icons.auto_awesome_rounded, '必杀技', PetTheme.iceAccent, () {
                Get.to(() => const SkillsPage());
              }),
            ],
          ),
          const SizedBox(height: 10),
          Obx(() => Text('必杀技 · 已学会 ${c.unlockedSkillCount()}/${visibleSkillsForPet(c.activePetId.value).length}',
              style: const TextStyle(fontSize: PetType.label, color: PetTheme.textSub))),
        ],
      );

  Widget _roundAction(IconData icon, String label, Color color, VoidCallback onTap) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: PetTheme.minTapTarget + 8,
            height: PetTheme.minTapTarget + 8,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.white,
                shape: const CircleBorder(),
                elevation: 0,
                padding: EdgeInsets.zero,
              ),
              onPressed: onTap,
              child: Icon(icon, size: 26),
            ),
          ),
          const SizedBox(height: 5),
          Text(label,
              style: const TextStyle(
                  fontSize: PetType.label,
                  fontWeight: FontWeight.w600,
                  color: PetTheme.textMain)),
        ],
      );

  /// ⑤ 换装托盘（默认收起，点换装展开）：横向 4 件套装卡片
  /// BUG-002：Obx builder 顶层直接读 ownedOutfits / outfitId / fish，
  /// 再以不可变快照传给 itemBuilder，杜绝 GetX improper use 灰屏。
  Widget _outfitTray() =>       Obx(() {
        final owned = Set<String>.of(c.ownedOutfits);
        final selectedId = c.outfitId.value;
        final fish = l.fish.value;
        final list = outfitsForPet(c.activePetId.value);
        return Container(
          height: 148,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.86),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(PetRadius.tray)),
            border: Border(top: BorderSide(color: PetTheme.accent.withValues(alpha: 0.2))),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('换装 · 选一套',
                      style: TextStyle(fontSize: PetType.body, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
                  const Spacer(),
                  TextButton(
                    onPressed: () => trayOpen.value = false,
                    child: const Text('收起', style: TextStyle(fontSize: PetType.label, color: PetTheme.textSub)),
                  ),
                ],
              ),
              Expanded(
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => _outfitCard(
                    list[i],
                    owned: owned.contains(list[i].id),
                    selected: selectedId == list[i].id,
                    fish: fish,
                  ),
                ),
              ),
            ],
          ),
        );
      });

  Widget _outfitCard(OutfitDef o,
      {required bool owned, required bool selected, required int fish}) {
    final affordable = owned || fish >= o.price;
    return GestureDetector(
      onTap: () => _buyOutfit(o),
      child: Container(
        width: 84,
        decoration: BoxDecoration(
          color: selected ? PetTheme.accent.withValues(alpha: 0.14) : PetTheme.bgTop,
          borderRadius: BorderRadius.circular(PetRadius.field),
          border: Border.all(
              color: selected ? PetTheme.accent : PetTheme.accent.withValues(alpha: 0.2),
              width: selected ? 2 : 1),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              // 换装图缺失兜底（任务 #39）：小占位，不遮挡名称与价格
              child: Image(image: PetAssetImage(
                o.asset), width: 80, height: 62, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(Icons.checkroom_rounded,
                    size: 28, color: PetTheme.accent.withValues(alpha: 0.55))),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 4,
              child: Column(children: [
                Text(o.name,
                    style: const TextStyle(
                        fontSize: PetType.tiny, fontWeight: FontWeight.w600, color: PetTheme.textMain)),
                Text(owned ? (selected ? '穿着中' : '已拥有') : '${o.price} 鱼干',
                    style: TextStyle(
                        fontSize: PetType.micro,
                        color: owned
                            ? PetTheme.textSub
                            : (affordable ? PetTheme.accent : PetTheme.disabled))),
              ]),
            ),
            if (!owned)
              Positioned(
                top: 2,
                right: 2,
                child: Icon(Icons.lock_rounded,
                    size: 12, color: PetTheme.textSub.withValues(alpha: 0.7)),
              ),
          ],
        ),
      ),
    );
  }
}

class _TrianglePainter extends CustomPainter {
  final Color color;
  _TrianglePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(size.width * 0.45, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width * 0.85, size.height)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawLine(Offset(size.width * 0.45, 0), Offset(size.width * 0.85, size.height),
        Paint()..color = color..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _FloatingHeart extends StatefulWidget {
  final int id;
  const _FloatingHeart({required this.id});

  @override
  State<_FloatingHeart> createState() => _FloatingHeartState();
}

class _FloatingHeartState extends State<_FloatingHeart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Opacity(
          opacity: 1 - _c.value,
          child: Transform.translate(
            offset: Offset(0, -46 * _c.value),
            child: Icon(Icons.favorite_rounded,
                size: 14 + (widget.id % 6), color: PetTheme.intimacyPink),
          ),
        ),
      );
}
