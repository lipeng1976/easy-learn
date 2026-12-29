import '../data/pet_asset_store.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../data/pet_catalog_store.dart';
import '../data/pet_defs.dart';
import '../domain/pet_controller.dart';
import '../theme/pet_theme.dart';
import 'pet_home_page.dart';

/// §9.2 领养仪式 5 步：领养页 → 命名 → 确认支付 → 认主仪式 → 直达宠物主页。
/// 全程无负反馈、无倒计时、无强制阅读；命名预填让确认只需一次点击。
///
/// 合入主工程的改造（与评审版的差异）：
/// · [PetController.adopt] 已异步化（钱落库成功才认主），
///   [_confirm] 因此改为 `Future<void>`，按钮加 `busy` 防连点 ——
///   连点两次会发起两次 chargeAdoption，两次都成功就扣了两遍领养价。
/// · AppNav 换成 GetX 原生导航（`Get.offAll` / `Get.back`）。
/// · v37 多宠物：[AdoptPage.petId] 指定要领养哪只（从萌宠列表卡传入）。
///   缺省回落活动宠物（单只时代语义不变）。预填名 / 立绘 / 价格 /
///   按钮文案全部按 [petDefById] 分流，不再硬编码「猫玲薇」。
class AdoptPage extends StatefulWidget {
  const AdoptPage({super.key, this.petId});

  /// 要领养的宠物 id（'cat' / 'xiaojiu' / 'rabbit'…）。缺省为活动宠物。
  final String? petId;

  @override
  State<AdoptPage> createState() => _AdoptPageState();
}

class _AdoptPageState extends State<AdoptPage>
    with SingleTickerProviderStateMixin {
  final c = Get.find<PetController>();
  final ceremony = false.obs;
  String? nameError;
  late final AnimationController _glow;
  late final PetDef _def;
  late final TextEditingController nameCtrl;

  /// 确认支付进行中：扣积分要 await 落库，期间按钮置灰防连点。
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    // 要领养哪只：显式 petId 优先，否则活动宠物，再兜底第一只已定义宠物。
    final pid = widget.petId ?? c.activePetId.value;
    _def = petDefById(pid) ?? PetCatalogStore.I.pets.first;
    nameCtrl = TextEditingController(text: _def.name);
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    _glow.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    final err = c.namePolicy.validate(nameCtrl.text);
    if (err != null) {
      setState(() => nameError = err);
      return;
    }
    setState(() {
      _busy = true;
      nameError = null;
    });
    final ok = await c.adopt(nameCtrl.text, petId: _def.id);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        nameError = c.toast.isNotEmpty ? c.toast : null;
      });
      return;
    }
    setState(() {
      _busy = false;
      nameError = null;
    });
    ceremony.value = true;
    _glow.forward(from: 0);
    // 认主仪式 ≤10 秒，第一版 1.6s 后直达主页；也保留「立即进入」
    Future.delayed(const Duration(milliseconds: 1600), () {
      if (mounted && ceremony.value) _enterHome();
    });
  }

  void _enterHome() {
    // 认主成功即直达主页：把领养页从栈里换掉，返回键不再回到领养页。
    // 但不能 offAll —— 那会把来时的个人信息页一起清掉，宠物主页的
    // 返回键就点不动了。用 off 只替换当前这一页，栈底保持原样。
    if (Get.key.currentState?.canPop() ?? false) {
      Get.off(() => const PetHomePage());
    } else {
      Get.offAll(() => const PetHomePage());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: PetTheme.pageGradient()),
        child: SafeArea(
          child: Obx(() => Stack(
                alignment: Alignment.center,
                children: [
                  Column(
                    children: [
                      _topBar(),
                      const Spacer(),
                      // 立绘 + 柔光地台（认主仪式光圈扩散复用 §3.4-4）
                      SizedBox(
                        height: 300,
                        child: Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            AnimatedBuilder(
                              animation: _glow,
                              builder: (_, _) {
                                final v = _glow.value;
                                return Container(
                                  width: 170 + v * 150,
                                  height: 30 + v * 20,
                                  margin: const EdgeInsets.only(bottom: 14),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.white.withValues(alpha: 0.25 + v * 0.45),
                                  ),
                                );
                              },
                            ),
                            // §9.2 步 1 平淡态；认主仪式后才切开心态（仪式沿用同一张立绘 + 光圈）
                            // 资产缺失（任务 #39 未迁移完）时回落爪印占位，不白屏
                            Image(image: PetAssetImage(
                              _def.portraitAsset), height: 250, fit: BoxFit.contain, errorBuilder: (_, _, _) => _PortraitFallback(height: 250)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      _bubble(),
                      const SizedBox(height: 18),
                      if (!ceremony.value) ...[_priceBar(), const SizedBox(height: 12), _nameField()],
                      if (ceremony.value) ...[_giftBar(), const SizedBox(height: 12)],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                        child: SizedBox(
                          width: double.infinity,
                          height: 54,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: PetTheme.accent,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: PetTheme.disabled,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(PetRadius.bigButton)),
                              elevation: 0,
                            ),
                            onPressed: ceremony.value
                                ? _enterHome
                                : (c.canAdoptFor(_def.id) && !_busy ? _confirm : null),
                            child: Text(
                              ceremony.value
                                  ? '去见我的 ${c.petName.value}'
                                  : _busy
                                      ? '正在支付…'
                                      : c.canAdoptFor(_def.id)
                                          ? '用 ${c.adoptCostFor(_def.id)} 积分接她回家'
                                          : '还差 ${c.adoptShortfallFor(_def.id)} 积分，再复习两天吧',
                              style: const TextStyle(fontSize: PetType.heading, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (c.toast.isNotEmpty)
                    Positioned(
                      top: 70,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: PetTheme.textMain.withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(PetRadius.card),
                        ),
                        child: Text(c.toast,
                            style: const TextStyle(fontSize: PetType.label, color: Colors.white)),
                      ),
                    ),
                ],
              )),
        ),
      ),
    );
  }

  Widget _topBar() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Get.back(),
              icon: const Icon(Icons.arrow_back_ios_new_rounded,
                  size: 20, color: PetTheme.textMain),
            ),
            Text('领养${_def.name}',
                style: const TextStyle(fontSize: PetType.screenTitle, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
            const Spacer(),
            Obx(() => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: PetTheme.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(PetRadius.card),
                  ),
                  child: Row(children: [
                    const Icon(Icons.emoji_events_rounded, size: 15, color: PetTheme.accent),
                    const SizedBox(width: 4),
                    Text('${c.ledger.points.value}',
                        style: const TextStyle(
                            fontSize: PetType.body, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
                  ]),
                )),
            const SizedBox(width: 10),
          ],
        ),
      );

  Widget _bubble() => Obx(() => Container(
        margin: const EdgeInsets.symmetric(horizontal: 28),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(PetRadius.card),
          border: Border.all(color: PetTheme.accent.withValues(alpha: 0.22)),
        ),
        child: Text(
          c.bubbleText.value,
          textAlign: TextAlign.center,
          style: const TextStyle(
              fontSize: PetType.body,
              fontFamily: PetTheme.bubbleFont,
              color: PetTheme.textMain,
              height: 1.5),
        ),
      ));

  Widget _priceBar() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Obx(() => Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: PetTheme.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(PetRadius.card),
              ),
              child: Row(
                children: [
                  const Icon(Icons.emoji_events_rounded, color: PetTheme.accent, size: 18),
                  const SizedBox(width: 8),
                  Text('领养价 ${c.adoptCostFor(_def.id)} 积分',
                      style: const TextStyle(
                          fontSize: PetType.body, fontWeight: FontWeight.w600, color: PetTheme.textMain)),
                  const Spacer(),
                  Text('我的积分 ${c.ledger.points.value}',
                      style: const TextStyle(fontSize: PetType.label, color: PetTheme.textSub)),
                ],
              ),
            )),
      );

  Widget _nameField() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 6),
              child: Text('给她起个名字吧（2~8 字，可改）',
                  style: TextStyle(fontSize: PetType.label, color: PetTheme.textSub)),
            ),
            TextField(
              controller: nameCtrl,
              maxLength: 8,
              onChanged: (_) {
                if (nameError != null) setState(() => nameError = null);
              },
              decoration: InputDecoration(
                filled: true,
                fillColor: Colors.white,
                counterText: '',
                errorText: nameError,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(PetRadius.card),
                  borderSide: BorderSide(color: PetTheme.accent.withValues(alpha: 0.35)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(PetRadius.card),
                  borderSide: BorderSide(color: PetTheme.accent.withValues(alpha: 0.35)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(PetRadius.card),
                  borderSide: const BorderSide(color: PetTheme.accent, width: 2),
                ),
              ),
              style: const TextStyle(fontSize: PetType.heading, color: PetTheme.textMain),
            ),
          ],
        ),
      );

  Widget _giftBar() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: PetTheme.fishBlue.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(PetRadius.card),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.restaurant_rounded, color: PetTheme.fishBlue, size: 18),
              const SizedBox(width: 8),
              Text('首包赠礼 · ${petDefById(_def.id)?.welcomeFish ?? c.config.welcomeFish} 条鱼干',
                  style: const TextStyle(
                      fontSize: PetType.body, fontWeight: FontWeight.w600, color: PetTheme.textMain)),
            ],
          ),
        ),
      );
}

/// 立绘资产缺失时的兜底占位（任务 #39 资产未迁移完时不白屏）。
/// 与 pet_entry_cards 的 errorBuilder 同一语义：柔光圆台 + 爪印。
class _PortraitFallback extends StatelessWidget {
  const _PortraitFallback({this.height = 200});

  final double height;

  @override
  Widget build(BuildContext context) => Container(
        width: height,
        height: height,
        decoration: BoxDecoration(
          color: PetTheme.accent.withValues(alpha: 0.18),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.pets_rounded, size: height * 0.5, color: PetTheme.accent),
      );
}
