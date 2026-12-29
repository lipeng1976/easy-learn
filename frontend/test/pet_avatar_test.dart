import 'package:easy_learn_app/pet/avatar/pet_avatar_parts.dart';
import 'package:easy_learn_app/pet/widgets/pet_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 方案「拆件绑骨」原型的验收：部件齐、会眨眼、点不同部位有不同反应，
/// 非基础立绘（冰形态等）仍然走整图不回归。

double _scaleYOf(WidgetTester tester, String key) {
  final t = tester.widget<Transform>(find.byKey(ValueKey(key)));
  return t.transform.storage[5]; // 矩阵 y 轴缩放
}

double _rotOf(WidgetTester tester, String key) {
  final t = tester.widget<Transform>(find.byKey(ValueKey(key)));
  final m = t.transform.storage;
  return m[1]; // rotationZ 的 sin 分量
}

Future<void> _pumpAvatar(
  WidgetTester tester, {
  String asset = petAvatarBaseAsset,
  bool enableRig = true,
  ValueChanged<PetAvatarZone>? onInteract,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: PetAvatar(
            asset: asset,
            size: 300,
            enableRig: enableRig,
            onInteract: onInteract,
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
}

/// 画布坐标 → 屏幕上该点（PetAvatar 是 1024 画布按 300 逻辑像素缩放）。
Offset _canvasToScreen(WidgetTester tester, Offset canvas) {
  final topLeft = tester.getTopLeft(find.byType(PetAvatar));
  return topLeft + canvas * (300 / petAvatarCanvas);
}

void main() {
  testWidgets('基础立绘走拆件：8 个部件齐、无异常', (tester) async {
    await _pumpAvatar(tester);

    for (final key in [
      'pet_avatar_head',
      'pet_avatar_eye_l',
      'pet_avatar_eye_r',
      'pet_avatar_ear_l',
      'pet_avatar_ear_r',
      'pet_avatar_ribbon_l',
      'pet_avatar_ribbon_r',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: '$key 应挂上');
    }
    // 8 张部件图：两条飘带 + 身体 + 头 + 双眼 + 双耳
    expect(find.byType(Image), findsNWidgets(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets('待机会眨眼：双眼 Y 缩放周期落到接近闭合，之后再睁开', (tester) async {
    await _pumpAvatar(tester);
    expect(_scaleYOf(tester, 'pet_avatar_eye_l'), closeTo(1.0, 0.01),
        reason: '刚打开时睁眼');

    var minScale = 1.0;
    // 首次眨眼在 2.4~5.0s 后的随机时刻触发，按 50ms 步进覆盖它
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      final s = _scaleYOf(tester, 'pet_avatar_eye_l');
      if (s < minScale) minScale = s;
    }
    expect(minScale, lessThan(0.5), reason: '60 个 50ms 步进内必然眨眼一次');
    // 眨完复原
    await tester.pump(const Duration(milliseconds: 200));
    expect(_scaleYOf(tester, 'pet_avatar_eye_l'), closeTo(1.0, 0.02));
  });

  testWidgets('点触分区：耳朵 / 头 / 飘带 / 身体 命中不同部位', (tester) async {
    final seen = <PetAvatarZone>[];
    await _pumpAvatar(tester, onInteract: seen.add);

    Future<void> tapCanvas(Offset p) async {
      await tester.tapAt(_canvasToScreen(tester, p));
      await tester.pump(const Duration(milliseconds: 120));
    }

    await tapCanvas(const Offset(420, 60)); // 左耳
    await tapCanvas(const Offset(605, 60)); // 右耳
    await tapCanvas(const Offset(512, 240)); // 头
    await tapCanvas(const Offset(330, 780)); // 左飘带
    await tapCanvas(const Offset(690, 780)); // 右飘带
    await tapCanvas(const Offset(512, 470)); // 身体（腰）

    expect(seen, [
      PetAvatarZone.earLeft,
      PetAvatarZone.earRight,
      PetAvatarZone.head,
      PetAvatarZone.ribbonLeft,
      PetAvatarZone.ribbonRight,
      PetAvatarZone.body,
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点触有反应：摸头时耳朵/飘带跟着动，点飘带甩动更大', (tester) async {
    final seen = <PetAvatarZone>[];
    await _pumpAvatar(tester, onInteract: seen.add);

    // 摸头（画布 (512, 240)）：反应窗口约 520ms 的中点附近取最大幅
    // 第一帧让反应动画起跑，第二帧才推进到 230ms（Ticker 首帧 elapsed=0）。
    await tester.tapAt(_canvasToScreen(tester, const Offset(512, 240)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 230));
    expect(seen, [PetAvatarZone.head]);
    expect(tester.takeException(), isNull);
    // 摸头联动：头部倾角明显偏离待机微摆（待机 ≤0.01 rad）
    expect(_rotOf(tester, 'pet_avatar_head').abs(), greaterThan(0.025),
        reason: '摸头应点头');
    expect(_rotOf(tester, 'pet_avatar_ear_l').abs(), greaterThan(0.02),
        reason: '摸头时耳朵跟着压一下');

    await tester.pump(const Duration(milliseconds: 400)); // 反应结束回位
    expect(seen, [PetAvatarZone.head]);

    // 点左飘带：左飘带甩动幅度 > 右飘带（右飘带只做小幅联动）
    await tester.tapAt(_canvasToScreen(tester, const Offset(330, 780)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 230));
    expect(seen.last, PetAvatarZone.ribbonLeft);
    final leftSwing = _rotOf(tester, 'pet_avatar_ribbon_l').abs();
    final rightSwing = _rotOf(tester, 'pet_avatar_ribbon_r').abs();
    expect(leftSwing, greaterThan(0.07), reason: '被点的飘带大幅摆动');
    expect(leftSwing, greaterThan(rightSwing * 1.4), reason: '另一条只轻带');
    expect(tester.takeException(), isNull);
  });

  testWidgets('非基础立绘（冰形态）仍走整图，点一下仍回调 body，不回归', (tester) async {
    final seen = <PetAvatarZone>[];
    await _pumpAvatar(
      tester,
      asset: 'assets/images/猫玲薇/pet_maolingwei_ice.png',
      onInteract: seen.add,
    );

    expect(find.byKey(const ValueKey('pet_avatar_head')), findsNothing,
        reason: '非基础立绘不拆件');
    expect(find.byType(Image), findsOneWidget, reason: '回退整图');
    await tester.tap(find.byType(PetAvatar));
    await tester.pump(const Duration(milliseconds: 50));
    expect(seen, [PetAvatarZone.body]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('enableRig=false 可整图回退（测试可控开关）', (tester) async {
    await _pumpAvatar(tester, enableRig: false);
    expect(find.byKey(const ValueKey('pet_avatar_head')), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('petAvatarZoneAt：耳朵优先于头、飘带优先于身体', () {
    expect(petAvatarZoneAt(const Offset(420, 60)), PetAvatarZone.earLeft);
    expect(petAvatarZoneAt(const Offset(605, 60)), PetAvatarZone.earRight);
    expect(petAvatarZoneAt(const Offset(512, 240)), PetAvatarZone.head);
    expect(petAvatarZoneAt(const Offset(330, 780)), PetAvatarZone.ribbonLeft);
    expect(petAvatarZoneAt(const Offset(690, 780)), PetAvatarZone.ribbonRight);
    expect(petAvatarZoneAt(const Offset(512, 470)), PetAvatarZone.body);
    expect(petAvatarZoneAt(const Offset(-20, -20)), PetAvatarZone.body,
        reason: '画布外不算任何部位');
  });
}
