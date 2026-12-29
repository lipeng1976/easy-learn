import '../data/pet_asset_store.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../avatar/pet_avatar_parts.dart';

/// 宠物立绘上被点中的部位（A 方案拆件后的命中区）。
enum PetAvatarZone { earLeft, earRight, head, ribbonLeft, ribbonRight, body }

/// 1024 画布坐标 → 命中区。耳朵优先于头，飘带优先于身体。
PetAvatarZone petAvatarZoneAt(Offset p) {
  if (petAvatarEarLHit.contains(p)) return PetAvatarZone.earLeft;
  if (petAvatarEarRHit.contains(p)) return PetAvatarZone.earRight;
  if (petAvatarRibbonLHit.contains(p)) return PetAvatarZone.ribbonLeft;
  if (petAvatarRibbonRHit.contains(p)) return PetAvatarZone.ribbonRight;
  if (petAvatarHeadHit.contains(p)) return PetAvatarZone.head;
  return PetAvatarZone.body;
}

typedef PetAvatarFallbackBuilder = Widget Function(BuildContext context);

/// A 方案「拆件绑骨」原型：把一个静态立绘拆成 8 个部件（身体 / 头 / 双眼 /
/// 双耳叠加层 / 两条飘带），用关节变换做出待机与点触互动。
///
/// - 待机：眨眼（随机间隔 2.4~5s，双眼沿 Y 压扁）、耳朵微颤、飘带轻摆、头部轻点；
/// - 点触：按命中区（耳朵 / 头 / 飘带 / 身体）播放对应反应，并通过 [onInteract]
///   通知页面（页面照旧做抚摸落库、爱心与气泡）；
/// - 只有基础立绘 [petAvatarBaseAsset] 走拆件；冰形态 / 难过 / 换装等其他立绘
///   以及拆件关闭时，回退为整图 `Image.asset`，行为与改造前一致。
///
/// 坐标都在 1024×1024 设计画布里，由 `FittedBox` 统一缩放，所以命中区与
/// 部件几何可以直接用 [pet_avatar_parts.dart] 的常量。
class PetAvatar extends StatefulWidget {
  const PetAvatar({
    super.key,
    required this.asset,
    this.size = 300,
    this.onInteract,
    this.fallbackBuilder,
    this.enableRig = true,
  });

  /// 当前应显示的立绘资产（与 [PetController.portraitAsset] 一致）。
  final String asset;

  /// 显示边长（正方形，逻辑像素）。
  final double size;

  /// 点中某个部位时回调（页面用它触发抚摸 / 爱心 / 气泡）。
  final ValueChanged<PetAvatarZone>? onInteract;

  /// 非拆件立绘或图片缺失时的占位（沿用页面的兜底）。
  final PetAvatarFallbackBuilder? fallbackBuilder;

  /// 测试可关掉拆件，验证回退整图路径。
  final bool enableRig;

  @override
  State<PetAvatar> createState() => _PetAvatarState();
}

class _PetAvatarState extends State<PetAvatar> with TickerProviderStateMixin {
  /// 待机 8s 循环时钟（各部件用不同相位的正弦）。
  late final AnimationController _idle;

  /// 眨眼 160ms（0→1 的脉冲里眼睛先闭后睁）。
  late final AnimationController _blink;

  /// 点触反应 520ms（0→1 的脉冲里该部位做一次动作并回位）。
  late final AnimationController _react;

  late final Listenable _anim;

  final math.Random _rng = math.Random();
  Timer? _blinkTimer;
  PetAvatarZone? _reactZone;

  bool get _rigEnabled =>
      widget.enableRig && widget.asset == petAvatarBaseAsset;

  @override
  void initState() {
    super.initState();
    _idle = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    _react = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _anim = Listenable.merge([_idle, _blink, _react]);
    _scheduleBlink();
  }

  @override
  void didUpdateWidget(covariant PetAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_rigEnabled) {
      _blinkTimer?.cancel();
      _blinkTimer = null;
      _reactZone = null;
    } else if (_blinkTimer == null) {
      _scheduleBlink();
    }
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _idle.dispose();
    _blink.dispose();
    _react.dispose();
    super.dispose();
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer(Duration(milliseconds: 2400 + _rng.nextInt(2600)), () {
      if (!mounted) return;
      _blink.forward(from: 0).whenCompleteOrCancel(() {
        if (mounted && _rigEnabled) _scheduleBlink();
      });
    });
  }

  void _handleTap(Offset localPosition) {
    final zone = petAvatarZoneAt(localPosition);
    _reactZone = zone;
    _react.forward(from: 0);
    widget.onInteract?.call(zone);
  }

  @override
  Widget build(BuildContext context) {
    if (!_rigEnabled) return _buildFallback(context);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: petAvatarCanvas,
          height: petAvatarCanvas,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _handleTap(d.localPosition),
            child: AnimatedBuilder(
              animation: _anim,
              builder: (_, _) => _buildRig(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFallback(BuildContext context) {
    final placeholder = widget.fallbackBuilder?.call(context) ??
        SizedBox(width: widget.size, height: widget.size);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onInteract?.call(PetAvatarZone.body),
        child: Image(image: PetAssetImage(
          widget.asset), fit: BoxFit.contain, errorBuilder: (_, _, _) => placeholder),
      ),
    );
  }

  Widget _buildRig() {
    final t = _idle.value; // 0..1，8s 一圈
    double wave(double phase) => math.sin((t + phase) * 2 * math.pi);
    final pulse = math.sin(math.pi * _react.value).clamp(0.0, 1.0);
    final z = _reactZone;
    double at(PetAvatarZone zone, double v) => z == zone ? v * pulse : 0.0;

    // 头部：待机轻点 + 摸头/耳朵/飘带/身体时的联动
    final headAngle = 0.010 * wave(0.0) +
        at(PetAvatarZone.head, 0.050) +
        at(PetAvatarZone.body, 0.015) +
        at(PetAvatarZone.ribbonLeft, -0.020) +
        at(PetAvatarZone.ribbonRight, 0.020) +
        at(PetAvatarZone.earLeft, -0.012) +
        at(PetAvatarZone.earRight, 0.012);

    // 耳朵：待机微颤；点哪只耳朵哪只压一下（幅度控制在 ~5° 内，避免叠加层重影过重）
    final earLAngle = 0.020 * wave(0.18) +
        at(PetAvatarZone.earLeft, -0.10) +
        at(PetAvatarZone.earRight, 0.03) +
        at(PetAvatarZone.head, -0.05) +
        at(PetAvatarZone.body, -0.03);
    final earRAngle = -0.020 * wave(0.18) +
        at(PetAvatarZone.earRight, 0.10) +
        at(PetAvatarZone.earLeft, -0.03) +
        at(PetAvatarZone.head, 0.05) +
        at(PetAvatarZone.body, 0.03);

    // 飘带：待机慢摆；点飘带大幅甩一下，其他部位轻带一下
    final ribbonLAngle = 0.040 * wave(0.35) +
        at(PetAvatarZone.ribbonLeft, -0.11) +
        at(PetAvatarZone.ribbonRight, 0.03) +
        at(PetAvatarZone.head, -0.05) +
        at(PetAvatarZone.body, -0.06) +
        at(PetAvatarZone.earLeft, -0.02);
    final ribbonRAngle = -0.040 * wave(0.35) +
        at(PetAvatarZone.ribbonRight, 0.11) +
        at(PetAvatarZone.ribbonLeft, -0.03) +
        at(PetAvatarZone.head, 0.05) +
        at(PetAvatarZone.body, 0.06) +
        at(PetAvatarZone.earRight, 0.02);

    // 眨眼：sin 脉冲把眼睛沿 Y 压到 5%
    final blinkAmt = math.sin(math.pi * _blink.value).clamp(0.0, 1.0);
    final eyeScaleY = 1.0 - 0.95 * blinkAmt;

    // 点身体/头时整只轻轻弹一下
    final bounce = -pulse *
        (z == PetAvatarZone.body
            ? 14.0
            : z == PetAvatarZone.head
                ? 7.0
                : 0.0);

    return Transform.translate(
      offset: Offset(0, bounce),
      child: Stack(
        children: [
          _placed(
            petAvatarRibbonLPart,
            petAvatarRibbonLRect,
            rotation: ribbonLAngle,
            pivot: petAvatarRibbonLPivot,
            transformKey: const ValueKey('pet_avatar_ribbon_l'),
          ),
          _placed(
            petAvatarRibbonRPart,
            petAvatarRibbonRRect,
            rotation: ribbonRAngle,
            pivot: petAvatarRibbonRPivot,
            transformKey: const ValueKey('pet_avatar_ribbon_r'),
          ),
          _placed(petAvatarBodyPart, petAvatarBodyRect),
          Positioned.fill(
            child: Transform(
              key: const ValueKey('pet_avatar_head'),
              alignment: FractionalOffset(
                petAvatarHeadPivot.dx / petAvatarCanvas,
                petAvatarHeadPivot.dy / petAvatarCanvas,
              ),
              transform: Matrix4.identity()..rotateZ(headAngle),
              child: Stack(
                children: [
                  _placed(petAvatarHeadPart, petAvatarHeadRect),
                  _placed(
                    petAvatarEarLPart,
                    petAvatarEarLRect,
                    rotation: earLAngle,
                    pivot: petAvatarEarLPivot,
                    transformKey: const ValueKey('pet_avatar_ear_l'),
                  ),
                  _placed(
                    petAvatarEarRPart,
                    petAvatarEarRRect,
                    rotation: earRAngle,
                    pivot: petAvatarEarRPivot,
                    transformKey: const ValueKey('pet_avatar_ear_r'),
                  ),
                  _placed(
                    petAvatarEyeLPart,
                    petAvatarEyeLRect,
                    scaleY: eyeScaleY,
                    pivot: petAvatarEyeLCenter,
                    transformKey: const ValueKey('pet_avatar_eye_l'),
                  ),
                  _placed(
                    petAvatarEyeRPart,
                    petAvatarEyeRRect,
                    scaleY: eyeScaleY,
                    pivot: petAvatarEyeRCenter,
                    transformKey: const ValueKey('pet_avatar_eye_r'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 把一张部件图按 1024 画布坐标摆好，并绕 [pivot] 做旋转 / 纵向缩放。
  Widget _placed(
    String asset,
    Rect rect, {
    double rotation = 0,
    double scaleY = 1,
    Offset? pivot,
    Key? transformKey,
  }) {
    final w = rect.width;
    final h = rect.height;
    final pv = pivot ?? rect.center;
    final img = Image(image: PetAssetImage(
      asset), fit: BoxFit.fill, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => const SizedBox.shrink());
    Widget child = img;
    if (rotation != 0 || scaleY != 1 || transformKey != null) {
      final m = Matrix4.identity();
      if (rotation != 0) m.rotateZ(rotation);
      if (scaleY != 1) m.multiply(Matrix4.diagonal3Values(1, scaleY, 1));
      child = Transform(
        key: transformKey,
        alignment: FractionalOffset((pv.dx - rect.left) / w, (pv.dy - rect.top) / h),
        transform: m,
        child: img,
      );
    }
    return Positioned(
      left: rect.left,
      top: rect.top,
      width: w,
      height: h,
      child: child,
    );
  }
}
