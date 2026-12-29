import '../data/pet_asset_store.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../domain/pet_controller.dart';
import '../pages/pet_home_page.dart';
import '../services/pet_speech.dart';
import '../theme/pet_theme.dart';

/// §9.4 宠物表现层：独立订阅 PetController，业务页零宠物引用。
///
/// 未领养（petAdopted=false）或隐藏陪伴条时，所有组件返回 SizedBox.shrink()，
/// 保证「未领养 = 一切如常」是结构性事实。
///
/// 合入主工程的接线状态：
/// - [PetCheckInStrip] 已挂进 `lib/pages/student/checkin_page.dart` 的详情态；
/// - [PetCheckInEmerge] 已挂进同页 [_RunSection] 的结算分支，负责
///   「从**屏幕右边缘**爬出 + 随机形状彩色话框 + ✗ 关闭 / 点宠物进互动页」；
///   原位只保留费曼复述与积分脚注；
/// - [PetWrongBandage] 仍未挂（错题本那边还没开线）。
///
/// 接线方式：业务页在结算点插入，宠物模块依旧不反向 import 业务模块
/// —— 单向依赖不变。
///
/// 守卫：`Get.isRegistered<PetController>()`。宠物模块由 [ensurePetModules]
/// 幂等注册（学生首页 `initState` 已调用）；但直接打开业务页、测试环境或
/// 注册异步尚未完成时仍可能先挂载这些组件，无守卫的 `Get.find` 会当场抛
/// not found。守卫判据与发布侧 `Get.isRegistered<PetEventBus>()` 同口径：
/// 未注册 = 未领养语境 = 一切如常。
class PetCheckInStrip extends StatefulWidget {
  const PetCheckInStrip({super.key});

  @override
  State<PetCheckInStrip> createState() => _PetCheckInStripState();
}

/// ✗ 只收起**本次进入页面**的陪伴条（本地态，不写 [PetController.showCompanionOverlay]）。
///
/// 以前这里直接置 `showCompanionOverlay.value = false`：那是全局总开关，
/// 点一次整只宠物连同结算爬出浮层一起永久消失，且没有任何重新打开入口——
/// 2026-12-26 用户报「关了以后就一直出不来了」。
class _PetCheckInStripState extends State<PetCheckInStrip> {
  bool _hidden = false;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<PetController>()) return const SizedBox.shrink();
    final c = Get.find<PetController>();
    return Obx(() {
      if (_hidden ||
          !c.petAdopted.value ||
          !c.showCompanionOverlay.value) {
        return const SizedBox.shrink();
      }
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(PetRadius.card),
          border: Border.all(color: PetTheme.accent.withValues(alpha: 0.2)),
        ),
        child: Row(
          children: [
            Image(image: PetAssetImage(c.portraitAsset), width: 28, height: 28, fit: BoxFit.cover),
            const SizedBox(width: 8),
            Expanded(
              child: Text(c.bubbleText.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: PetType.caption,
                      fontFamily: PetTheme.bubbleFont,
                      color: PetTheme.textMain)),
            ),
            SizedBox(
              width: PetTheme.minTapTarget,
              height: PetTheme.minTapTarget,
              child: IconButton(
                onPressed: () => setState(() => _hidden = true),
                icon: const Icon(Icons.close_rounded, size: 18, color: PetTheme.textSub),
                tooltip: '隐藏陪伴条',
              ),
            ),
          ],
        ),
      );
    });
  }
}

/// 结算数字下方追加的宠物台词行（数字本身不动）
class PetCheckInResultLine extends StatelessWidget {
  final int earnedPoints;
  const PetCheckInResultLine({super.key, required this.earnedPoints});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<PetController>()) return const SizedBox.shrink();
    final c = Get.find<PetController>();
    return Obx(() {
      if (!c.petAdopted.value || !c.showCompanionOverlay.value) {
        return const SizedBox.shrink();
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 20, color: PetTheme.dividerWarm),
          Row(
            children: [
              Image(image: PetAssetImage(c.portraitAsset), width: 26, height: 26, fit: BoxFit.cover),
              const SizedBox(width: 8),
              Expanded(
                child: Text(c.bubbleText.value,
                    style: const TextStyle(
                        fontSize: PetType.label,
                        fontFamily: PetTheme.bubbleFont,
                        color: PetTheme.textMain,
                        height: 1.4)),
              ),
            ],
          ),
          if (c.feynmanOpen.value)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SizedBox(
                height: PetTheme.minTapTarget,
                child: OutlinedButton.icon(
                  // correctFeynman 已异步化：Future<void> 赋给 VoidCallback
                  // 在 Dart 里合法（void 是顶类型），点击即发、落库后台完成。
                  onPressed: c.correctFeynman,
                  icon: const Icon(Icons.school_rounded, size: 16),
                  label: const Text('我来纠正她（亲密度 +2）',
                      style: TextStyle(fontSize: PetType.label, fontWeight: FontWeight.w600)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: PetTheme.accent,
                    side: BorderSide(color: PetTheme.accent.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PetRadius.card)),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 6),
          Text('积分 +$earnedPoints · 鱼干 0',
              style: const TextStyle(fontSize: PetType.tiny, color: PetTheme.textSub)),
        ],
      );
    });
  }
}

// ============================ 屏幕边缘爬出演出 ============================

/// 演出动作档位：爬出段人人都有，弹跳只给高光时刻。
enum PetEmergeLevel { milestone, allCorrect, normal }

/// 演出档位的判据（**只此一处**，页面与测试都读它）。
///
/// 语气优先：错了题（[PetCheckinTone.careful] / [strict]）只爬不弹，
/// 哪怕当天是里程碑 —— 「批评的话配庆祝的弹跳」是错的。
/// 全对时再看里程碑（[PetConfig.fishForMilestone]）：配置改里程碑天时，
/// 发奖与演出必须一起改。
PetEmergeLevel petEmergeLevelOf(PetController c) {
  if (c.bubbleTone.value != PetCheckinTone.praise) {
    return PetEmergeLevel.normal;
  }
  if (c.config.fishForMilestone(c.streakDays.value) > 0) {
    return PetEmergeLevel.milestone;
  }
  if (c.feynmanOpen.value) return PetEmergeLevel.allCorrect;
  return PetEmergeLevel.normal;
}

/// 演出幅度参数。**全部收在这里一处**，不散进 build。
///
/// 方向是「从屏幕右边缘外往左」：浮层贴 `Positioned(right: 0)`，
/// `slideOver` 大于头像宽度以保证起演首帧整只宠物都在屏外。
class PetEmergeMetrics {
  const PetEmergeMetrics._();

  /// 滑入时长（easeOutBack 自带过冲）。
  static const Duration slideIn = Duration(milliseconds: 420);

  /// 弹跳时长。里程碑比全对多一段，所以两档不同长。
  static const Duration bounceAllCorrect = Duration(milliseconds: 560);
  static const Duration bounceMilestone = Duration(milliseconds: 900);

  /// 归位时长。
  static const Duration settle = Duration(milliseconds: 300);

  /// 整段演出总时长（动画 controller 按它建，测试也按它等）。
  static Duration totalOf(PetEmergeLevel level) => switch (level) {
        PetEmergeLevel.milestone => slideIn + bounceMilestone + settle,
        PetEmergeLevel.allCorrect => slideIn + bounceAllCorrect + settle,
        PetEmergeLevel.normal => slideIn + settle,
      };

  /// 弹跳段时长。普通档为 `Duration.zero` —— 这就是「只给全对和里程碑
  /// 加弹跳」的字面实现。
  static Duration bounceOf(PetEmergeLevel level) => switch (level) {
        PetEmergeLevel.milestone => bounceMilestone,
        PetEmergeLevel.allCorrect => bounceAllCorrect,
        PetEmergeLevel.normal => Duration.zero,
      };

  /// 弹跳向上幅度（像素）。普通档为 0。
  static double bounceUpOf(PetEmergeLevel level) => switch (level) {
        PetEmergeLevel.milestone => 22.0,
        PetEmergeLevel.allCorrect => 14.0,
        PetEmergeLevel.normal => 0,
      };

  /// 横向滑入幅度（像素）。起点在**屏幕右边缘外侧**：必须大于头像宽度，
  /// 保证起演首帧整只宠物都在屏外，是真「爬出来」而不是原地冒头。
  static const double slideOver = 148.0;

  /// 弹跳时的轻微倾角（弧度）。弹跳段用它做 `sin` 的幅度上限。
  static const double tilt = 0.12;

  /// 浮层头像尺寸（2026-12-26 用户报「弹出的萌宠太小了」：64 → 112，
  /// 大图才看得清爬行动作与表情；静态基准行仍用 26/28）。
  static const double avatarSize = 112.0;

  /// 漫画话框尺寸（宽会按屏宽夹取，防窄屏溢出）。
  static const double bubbleWidth = 280.0;
  static const double bubbleHeight = 132.0;

  /// 爬行段的起伏幅度与摆动倾角（像素 / 弧度）。
  static const double crawlBob = 7.0;
  static const double crawlTilt = 0.09;

  /// 演出段的时间边界（占总时长的比例，0..1）。
  ///
  /// [slideEnd] 之前是滑入，[slideEnd, bounceEnd) 是弹跳，之后归位。
  static ({double slideEnd, double bounceEnd}) _phases(
      PetEmergeLevel level) {
    final total = totalOf(level).inMilliseconds.toDouble();
    final slideEnd = slideIn.inMilliseconds / total;
    final bounceEnd =
        (slideIn + bounceOf(level)).inMilliseconds / total;
    return (slideEnd: slideEnd, bounceEnd: bounceEnd);
  }

  /// 当前进度 `t`（0..1，已按总时长归一）对应的位移与倾角。
  ///
  /// 三段编排：
  ///  ① 滑入：`easeOutBack` 从右边缘外滑进（落点略过零位再回正）；
  ///  ② 弹跳：`sin(π·t)` 保证起跳与落地都是 0，中段最高，同时轻微倾斜；
  ///  ③ 归位：零位静止。
  static ({Offset offset, double tilt}) transformOf(
      PetEmergeLevel level, double t) {
    final phases = _phases(level);
    if (t < phases.slideEnd) {
      final p = Curves.easeOutBack.transform(t / phases.slideEnd);
      return (offset: Offset(slideOver * (1 - p), 0), tilt: 0);
    }
    if (t < phases.bounceEnd) {
      final p = (t - phases.slideEnd) / (phases.bounceEnd - phases.slideEnd);
      final wave = math.sin(math.pi * p);
      return (
        offset: Offset(0, -bounceUpOf(level) * wave),
        tilt: tilt * wave,
      );
    }
    return (offset: Offset.zero, tilt: 0);
  }
}

/// 结算浮动演出：宠物从**屏幕右边缘**爬出，说一句按错题数分档的彩色话。
///
/// ## 它的三件事
/// 1. 爬出动画：滑入段叠加「一步一颠」起伏与晃身，全对/里程碑再按档位弹跳；
/// 2. 话框：按 `quizId` 稳定随机四种形状，文字颜色按 [PetCheckinTone] 分级
///    （全对暖金橙崇拜 / 错 1-2 湖青提醒细致 / 错 ≥3 醒目红批评）；
/// 3. 交互：✗ 只关本次弹出（不动总开关），点宠物进 [PetHomePage] 互动界面。
///
/// ## 为什么用 Overlay
/// 结算卡在 `ListView` 里会被父级裁剪，「从屏幕边缘爬出」必须是屏幕级浮层；
/// `Overlay.insert` 走帧后回调（build 阶段插入会 markNeedsBuild 报错），
/// 动画逐帧靠 `_anim.addListener` 里的 `_entry?.markNeedsBuild()` 驱动 ——
/// 浮层在独立子树，原位 `setState` 通知不到它。
///
/// ## 幂等键
/// 「这一份卷演过了」跨 widget 重建存活：用 `quizId` 做键（与发奖防重键同源），
/// 关掉、换装或无关的 Rx 重建都不会让孩子看见宠物反复爬出来。
class PetCheckInEmerge extends StatefulWidget {
  const PetCheckInEmerge({
    super.key,
    required this.quizId,
    required this.earnedPoints,
    this.debugLevel,
    this.waitForCheckin = false,
  });

  /// 这一份卷的 id：演出的幂等键（同一份卷只演一次）。
  final String quizId;

  final int earnedPoints;

  /// 是否等这一份卷自己的 CheckIn 事件落到 [PetController.bubbleText]
  /// 之后才爬出。刚交卷的路径为 true —— 交卷结果先可见、CheckIn 事件
  /// 在积分记账后才发，不等的话浮层先演旧台词、随后被新台词顶掉
  /// （用户 2026-12-26 报「第一句闪过去没看清」）。
  /// 打开历史已完成卷时为 false：那时没有新事件，直接按当前气泡演。
  final bool waitForCheckin;

  /// 演出档位。null = 由控制器派生态自动判（线上路径）。
  ///
  /// 只在测试里传：真机路径上三档判据写在 [petEmergeLevelOf]，
  /// 与控制器发台词的三档一一对应，测试不该复制那份逻辑。
  final PetEmergeLevel? debugLevel;

  @override
  State<PetCheckInEmerge> createState() => _PetCheckInEmergeState();
}

/// 弹层的稳定键：测试按它找浮层（浮层走 Overlay，不在 PetCheckInEmerge 子树里）。
const Key kPetEmergeOverlayKey = Key('pet_emerge_overlay');
const Key kPetEmergeAvatarKey = Key('pet_emerge_avatar');

/// 漫画气泡形状。按 `quizId` 稳定随机，重建不跳形、不同卷轮换。
enum PetBubbleShape { rounded, oval, cloud, star, burst, note }

PetBubbleShape petBubbleShapeOf(String quizId) {
  // 稳定散列（不用 String.hashCode：不同运行时/版本不保证同串同值）。
  var h = 7;
  for (final c in quizId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return PetBubbleShape.values[h % PetBubbleShape.values.length];
}

/// 各形状的文字内边距：星形/爆炸形边缘收得多，文字缩进去一点；
/// 右上角统一给关闭按钮留位（免得按钮压住台词）。
EdgeInsets petBubbleTextPadding(PetBubbleShape shape) => switch (shape) {
      PetBubbleShape.star => const EdgeInsets.fromLTRB(34, 20, 48, 20),
      PetBubbleShape.burst => const EdgeInsets.fromLTRB(34, 20, 48, 20),
      PetBubbleShape.cloud => const EdgeInsets.fromLTRB(22, 18, 42, 22),
      _ => const EdgeInsets.fromLTRB(18, 16, 38, 18),
    };

/// 漫画话框画笔：六种轮廓（圆角带尖尾 / 椭圆带尖尾 / 云朵思考泡 /
/// 星形 / 爆炸尖刺 / 折角便签），1.2 细描边（之前 2 显得粗黑）。
class _BubbleShapePainter extends CustomPainter {
  const _BubbleShapePainter({
    required this.shape,
    required this.bg,
    required this.border,
  });

  final PetBubbleShape shape;
  final Color bg;
  final Color border;

  static const double _stroke = 1.2;

  Path _path(Size s) {
    final w = s.width;
    final h = s.height;
    final bodyH = h - 12;
    Path union(Path a, Path b) => Path.combine(PathOperation.union, a, b);
    Path tailFrom(Rect body) => Path()
      ..moveTo(body.right - w * 0.26, body.bottom - 1)
      ..lineTo(body.right - w * 0.18, h - 1)
      ..lineTo(body.right - w * 0.10, body.bottom - 1)
      ..close();
    switch (shape) {
      case PetBubbleShape.rounded:
        final body = Path()
          ..addRRect(RRect.fromRectAndRadius(
              Rect.fromLTWH(0, 0, w, bodyH), const Radius.circular(22)));
        return union(body, tailFrom(Rect.fromLTWH(0, 0, w, bodyH)));
      case PetBubbleShape.oval:
        final body = Path()..addOval(Rect.fromLTWH(0, 0, w, bodyH));
        return union(body, tailFrom(Rect.fromLTWH(0, 0, w, bodyH)));
      case PetBubbleShape.cloud:
        var p = Path()
          ..addRRect(RRect.fromRectAndRadius(
              Rect.fromLTWH(14, 14, w - 28, bodyH - 26),
              const Radius.circular(26)));
        final r = math.min(w, h) * 0.115;
        const bumps = <Offset>[
          Offset(0.10, 0.30),
          Offset(0.20, 0.14),
          Offset(0.40, 0.08),
          Offset(0.62, 0.07),
          Offset(0.82, 0.13),
          Offset(0.93, 0.30),
          Offset(0.93, 0.60),
          Offset(0.84, 0.78),
          Offset(0.62, 0.88),
          Offset(0.38, 0.89),
          Offset(0.17, 0.78),
          Offset(0.06, 0.58),
        ];
        for (final b in bumps) {
          final oval = Path()
            ..addOval(Rect.fromCircle(
                center: Offset(b.dx * w, b.dy * bodyH), radius: r));
          p = union(p, oval);
        }
        // 思考泡的小圆尾（朝右下指向宠物）
        p = union(
            p,
            Path()
              ..addOval(Rect.fromCircle(
                  center: Offset(w * 0.80, h - 8), radius: 5)));
        p = union(
            p,
            Path()
              ..addOval(Rect.fromCircle(
                  center: Offset(w * 0.90, h - 2), radius: 3)));
        return p;
      case PetBubbleShape.star:
        final cx = w / 2;
        final cy = bodyH / 2;
        final p = Path();
        for (var i = 0; i < 10; i++) {
          final a = -math.pi / 2 + i * math.pi / 5;
          final k = i.isEven ? 0.50 : 0.36; // 内径略胖，文字才装得下
          final x = cx + w * k * math.cos(a);
          final y = cy + bodyH * k * math.sin(a);
          if (i == 0) {
            p.moveTo(x, y);
          } else {
            p.lineTo(x, y);
          }
        }
        p.close();
        return p;
      case PetBubbleShape.burst:
        final cx = w / 2;
        final cy = bodyH / 2;
        final p = Path();
        const spikes = 14;
        for (var i = 0; i < spikes * 2; i++) {
          final a = -math.pi / 2 + i * math.pi / spikes;
          final k = i.isEven ? 0.51 : 0.42;
          final x = cx + w * k * math.cos(a);
          final y = cy + bodyH * k * math.sin(a);
          if (i == 0) {
            p.moveTo(x, y);
          } else {
            p.lineTo(x, y);
          }
        }
        p.close();
        return p;
      case PetBubbleShape.note:
        // 折角便签 + 右下尖尾，一笔连成一条外轮廓
        return Path()
          ..moveTo(0, 0)
          ..lineTo(w - 20, 0)
          ..lineTo(w, 20)
          ..lineTo(w, bodyH)
          ..lineTo(w * 0.84, bodyH)
          ..lineTo(w * 0.76, h - 1)
          ..lineTo(w * 0.66, bodyH)
          ..lineTo(0, bodyH)
          ..close()
          ..moveTo(w - 20, 0)
          ..lineTo(w - 20, 20)
          ..lineTo(w, 20);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _path(size);
    canvas.drawPath(path, Paint()..color = bg);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = border
        ..strokeWidth = _stroke
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _BubbleShapePainter old) =>
      old.shape != shape || old.bg != bg || old.border != border;
}

class _PetCheckInEmergeState extends State<PetCheckInEmerge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  OverlayEntry? _entry;

  /// 已经演过的那一份卷（演出幂等键）。null = 还没演过任何一份。
  String? _playedQuizId;

  /// 当前是否正在演出。
  bool _playing = false;

  /// 本次演出的台词与语气快照：起演那一刻锁定，演出中不再变。
  ///
  /// 之前直接读 `c.bubbleText.value` —— CheckIn 事件晚到时，浮层先演上一次
  /// 的旧台词、事件到了当场换成新台词（用户报「第一句闪过去没看清」）。
  String _line = '';
  PetCheckinTone _tone = PetCheckinTone.praise;

  /// 本次演出选中的形象图（起演时从宠物多张形象中随机抽一张并锁住）。
  String? _avatarAsset;

  @override
  void initState() {
    super.initState();
    // 先按最长的一档建，起演时按真实档位写回 duration。
    _anim = AnimationController(
      vsync: this,
      duration: PetEmergeMetrics.totalOf(PetEmergeLevel.milestone),
    );
    // 每帧都要重建：`AnimationController` 只是 `Listenable`，不挂监听
    // 宠物会整段演完才「啪」地出现一次。
    // 浮层在独立的 OverlayEntry 子树里，原位 setState 通知不到它，
    // 必须一并 markNeedsBuild —— 否则浮层永远停在 t=0 的屏外。
    _anim.addListener(() {
      if (mounted) setState(() {});
      _entry?.markNeedsBuild();
    });
  }

  @override
  void dispose() {
    unawaited(PetSpeech.stop());
    _entry?.remove();
    _entry = null;
    _anim.dispose();
    super.dispose();
  }

  bool _schedulePending = false;

  /// 起演。只在「这一份卷没演过 + 控制器已给出结论」时触发。
  ///
  /// 必须放到帧后：`didChangeDependencies` / Obx 的 `build` 都在 build 阶段，
  /// 当场 `Overlay.insert` 会 `markNeedsBuild` 触发
  /// "setState() or markNeedsBuild() called during build"。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedulePlay();
  }

  /// 换了另一份卷（同一位置复用 State）：清掉上一份的幂等键与残留浮层，
  /// 让新卷照常爬出来。没有这一条时 `didChangeDependencies` 不再触发，
  /// 第二份卷就永远不演。
  @override
  void didUpdateWidget(PetCheckInEmerge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.quizId == widget.quizId) return;
    _playedQuizId = null;
    _avatarAsset = null;
    // 浮层移除会触发 Overlay 重建，不能发生在 build 阶段。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(PetSpeech.stop());
      _entry?.remove();
      _entry = null;
      _schedulePending = false;
      _maybePlay();
    });
  }

  void _schedulePlay() {
    if (_schedulePending || _entry != null || _playedQuizId == widget.quizId) {
      return;
    }
    _schedulePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _schedulePending = false;
      _maybePlay();
    });
  }

  void _maybePlay() {
    if (!mounted || !Get.isRegistered<PetController>()) return;
    final c = Get.find<PetController>();
    if (!c.petAdopted.value || !c.showCompanionOverlay.value) return;
    if (_playedQuizId == widget.quizId || _entry != null) return;
    // 刚交卷时等这一份卷自己的 CheckIn 事件落到 bubbleText 再爬出：事件
    // 在积分记账之后才发，不等的话先演上一次的旧台词，随后被新台词当场顶掉。
    if (widget.waitForCheckin &&
        c.lastCheckinQuizId.value != widget.quizId) {
      return;
    }
    _playedQuizId = widget.quizId;
    _line = c.bubbleText.value;
    _tone = c.bubbleTone.value;
    _avatarAsset = c.pickEmergePortraitAsset(_tone);
    _entry = OverlayEntry(
        builder: (overlayContext) => _buildOverlay(c, overlayContext));
    Overlay.of(context).insert(_entry!);
    _play(petEmergeLevelOf(c));
    if (_line.trim().isNotEmpty) {
      unawaited(PetSpeech.speak(_line, petId: c.activePetId.value));
    }
  }

  Future<void> _play(PetEmergeLevel level) async {
    setState(() => _playing = true);
    _anim.duration = PetEmergeMetrics.totalOf(level);
    _anim.value = 0;
    await _anim.forward();
    if (!mounted) return;
    setState(() => _playing = false);
  }

  /// 本帧的爬出位移与倾角。
  ///
  /// 滑入段叠加「一步一颠」的爬行起伏与左右晃身；弹跳段沿用
  /// [PetEmergeMetrics.transformOf] 按档位分幅度。
  ({Offset offset, double tilt}) _transform(PetController c) {
    final level = petEmergeLevelOf(c);
    final tr = PetEmergeMetrics.transformOf(level, _anim.value);
    final slideEnd = PetEmergeMetrics.slideIn.inMilliseconds /
        PetEmergeMetrics.totalOf(level).inMilliseconds;
    if (_anim.value < slideEnd) {
      final p = _anim.value / slideEnd;
      final bob = math.sin(p * math.pi * 3).abs() *
          PetEmergeMetrics.crawlBob * (1 - p);
      final wiggle = math.sin(p * math.pi * 2) *
          PetEmergeMetrics.crawlTilt * (1 - p);
      return (
        offset: Offset(tr.offset.dx, tr.offset.dy - bob),
        tilt: tr.tilt + wiggle,
      );
    }
    return tr;
  }

  /// ✗ 只关本次弹出：不动 [PetController.showCompanionOverlay]，
  /// 下次打卡照样会爬出来。
  void _close() {
    unawaited(PetSpeech.stop());
    _entry?.remove();
    _entry = null;
    if (mounted) setState(() {});
  }

  Widget _buildOverlay(PetController c, BuildContext overlayContext) {
    final screenW = MediaQuery.maybeSizeOf(overlayContext)?.width ?? 360;
    final bubbleW = (screenW - PetEmergeMetrics.avatarSize - 12)
        .clamp(200.0, PetEmergeMetrics.bubbleWidth);
    return Obx(() {
      if (!c.petAdopted.value || !c.showCompanionOverlay.value) {
        return const SizedBox.shrink();
      }
      // 控制器一变就重判「这一份卷演过没有」。已演过的卷不重放。
      if (!_playing) _schedulePlay();
      final tr = _transform(c);
      final tone = _tone;
      final shape = petBubbleShapeOf(widget.quizId);
      final (Color textColor, Color bubbleBg) = switch (tone) {
        PetCheckinTone.praise => (PetTheme.tonePraise, PetTheme.bubblePraiseBg),
        PetCheckinTone.careful => (PetTheme.toneCareful, PetTheme.bubbleCarefulBg),
        PetCheckinTone.strict => (PetTheme.toneStrict, PetTheme.bubbleStrictBg),
      };
      final slideEnd = PetEmergeMetrics.slideIn.inMilliseconds /
          PetEmergeMetrics.totalOf(petEmergeLevelOf(c)).inMilliseconds;
      // 爬出过半才渐显话框：先看见宠物钻出来，再听见它说话。
      final bubbleOpacity =
          ((_anim.value / slideEnd - 0.45) / 0.55).clamp(0.0, 1.0);
      final textPad = petBubbleTextPadding(shape);
      return Positioned(
        key: kPetEmergeOverlayKey,
        right: 0,
        bottom: 96,
        child: Material(
          color: Colors.transparent,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // 气泡跟着头像一起动：dy 恒相等，dx 减半防文字糊。
              Transform.translate(
                offset: Offset(tr.offset.dx * 0.5, tr.offset.dy),
                child: Opacity(
                  opacity: bubbleOpacity,
                  child: SizedBox(
                    width: bubbleW,
                    height: PetEmergeMetrics.bubbleHeight,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _BubbleShapePainter(
                              shape: shape,
                              bg: bubbleBg,
                              border: textColor.withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Padding(
                            padding: textPad,
                            child: Text(
                              _line.isNotEmpty ? _line : c.bubbleText.value,
                              style: TextStyle(
                                fontSize: PetType.feature,
                                fontFamily: PetTheme.bubbleFont,
                                fontWeight: FontWeight.w800,
                                color: textColor,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 2,
                          top: 0,
                          child: SizedBox(
                            width: PetTheme.minTapTarget * 0.6,
                            height: PetTheme.minTapTarget * 0.6,
                            child: IconButton(
                              onPressed: _close,
                              icon: Icon(Icons.close_rounded,
                                  size: PetType.screenTitle, color: textColor),
                              tooltip: '关闭萌宠弹层',
                              padding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Transform.translate(
                offset: tr.offset,
                child: Transform.rotate(
                  angle: tr.tilt,
                  child: GestureDetector(
                    key: kPetEmergeAvatarKey,
                    onTap: () {
                      _close();
                      Get.to(() => const PetHomePage());
                    },
                    child: Image(image: PetAssetImage(
                      _avatarAsset ?? c.portraitAsset), width: PetEmergeMetrics.avatarSize, height: PetEmergeMetrics.avatarSize, fit: BoxFit.cover),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  /// 演出总时长（测试按它步进，见 [PetEmergeMetrics.totalOf]）。
  Duration get totalDuration => _anim.duration!;

  /// 演出是否已经跑完（未起演也算完）。
  bool get isFinished =>
      !_playing && (_anim.value >= 1 || _anim.duration == Duration.zero);

  /// 原位保留结算信息（费曼复述入口 + 积分脚注）；宠物本人挂在 Overlay
  /// 上贴**屏幕边缘**爬出，不被结算卡的边框裁剪。
  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<PetController>()) return const SizedBox.shrink();
    final c = Get.find<PetController>();
    return Obx(() {
      final adopted = c.petAdopted.value;
      final visible = c.showCompanionOverlay.value;
      // 读 lastCheckinQuizId：事件晚到时这次 build 会被它叫醒，再排帧后起演。
      final quizReady =
          !widget.waitForCheckin || c.lastCheckinQuizId.value == widget.quizId;
      if (!adopted || !visible) {
        return const SizedBox.shrink();
      }
      if (quizReady && _entry == null) _schedulePlay();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 20, color: PetTheme.dividerWarm),
          if (c.feynmanOpen.value)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SizedBox(
                height: PetTheme.minTapTarget,
                child: OutlinedButton.icon(
                  onPressed: c.correctFeynman,
                  icon: const Icon(Icons.school_rounded, size: 16),
                  label: const Text('我来纠正她（亲密度 +2）',
                      style: TextStyle(
                          fontSize: PetType.label, fontWeight: FontWeight.w600)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: PetTheme.accent,
                    side: BorderSide(
                        color: PetTheme.accent.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(PetRadius.card)),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 6),
          Text('积分 +${widget.earnedPoints} · 鱼干 0',
              style: const TextStyle(
                  fontSize: PetType.tiny, color: PetTheme.textSub)),
        ],
      );
    });
  }
}

/// §9.4 错题吞噬兽：绷带表现层，错题数据零改动；未领养时整卡不出现
class PetWrongBandage extends StatelessWidget {
  const PetWrongBandage({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<PetController>()) return const SizedBox.shrink();
    final c = Get.find<PetController>();
    return Obx(() {
      if (!c.petAdopted.value || !c.showCompanionOverlay.value) {
        return const SizedBox.shrink();
      }
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: PetTheme.warmCard(radius: 14),
        child: Row(
          children: [
            const Icon(Icons.healing_rounded, color: PetTheme.intimacyPink, size: 20),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('错题 · 分数比较',
                      style: TextStyle(
                          fontSize: PetType.body, fontWeight: FontWeight.w600, color: PetTheme.textMain)),
                  SizedBox(height: 2),
                  Text('它替你受伤了，贴个绷带',
                      style: TextStyle(fontSize: PetType.caption, color: PetTheme.textSub)),
                ],
              ),
            ),
            Image(image: PetAssetImage(c.portraitAsset), width: 28, height: 28, fit: BoxFit.cover),
            SizedBox(
              width: PetTheme.minTapTarget,
              height: PetTheme.minTapTarget,
              child: IconButton(
                onPressed: c.reviveWrong,
                icon: const Icon(Icons.favorite_rounded, size: 18, color: PetTheme.intimacyPink),
                tooltip: '教会啦，错题复活',
              ),
            ),
          ],
        ),
      );
    });
  }
}
