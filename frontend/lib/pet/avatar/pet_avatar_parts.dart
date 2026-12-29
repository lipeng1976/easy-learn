/// A 方案「拆件绑骨」原型的部件几何（1024 画布坐标）。
///
/// 素材由 `scripts/tools/split_pet_avatar.py` 从
/// `assets/images/猫玲薇/猫玲薇.png` 拆出到 `assets/images/pet_parts/`；
/// 本文件的 bbox / 支点 / 命中区常量与脚本里的常量一一对应，改一处要同步另一处。
///
/// 图层自下而上：飘带（左/右）→ 身体 → 头（含底图原耳）→ 双眼 → 双耳叠加层。
/// 头底板特意保留原耳作底，耳层只是边缘羽化的叠加层，摆动时不会露出透明洞。
library;

import 'dart:ui' show Offset, Rect;

/// 设计画布边长：所有部件坐标都在 1024×1024 里。
const double petAvatarCanvas = 1024;

/// 只有这张基础立绘有拆件；冰形态 / 难过 / 换装等仍走整图兜底。
const String petAvatarBaseAsset = 'assets/images/猫玲薇/猫玲薇.png';
const String petAvatarPartDir = 'assets/images/pet_parts/';

/// 部件在画布里的包围盒（与拆件脚本的 BBOX 常量一致）。
const Rect petAvatarBodyRect = Rect.fromLTRB(0, 318, 1024, 1024);
const Rect petAvatarHeadRect = Rect.fromLTRB(340, 0, 700, 322);
const Rect petAvatarEarLRect = Rect.fromLTRB(384, 4, 474, 122);
const Rect petAvatarEarRRect = Rect.fromLTRB(552, 4, 648, 122);
const Rect petAvatarEyeLRect = Rect.fromLTRB(444, 174, 516, 230);
const Rect petAvatarEyeRRect = Rect.fromLTRB(516, 174, 588, 230);
const Rect petAvatarRibbonLRect = Rect.fromLTRB(248, 636, 437, 913);
const Rect petAvatarRibbonRRect = Rect.fromLTRB(594, 636, 783, 913);

/// 关节支点（画布坐标）。
const Offset petAvatarHeadPivot = Offset(512, 282); // 颈部
const Offset petAvatarEarLPivot = Offset(450, 104);
const Offset petAvatarEarRPivot = Offset(578, 104);
const Offset petAvatarEyeLCenter = Offset(480, 202);
const Offset petAvatarEyeRCenter = Offset(552, 202);
const Offset petAvatarRibbonLPivot = Offset(404, 640); // 飘带顶部系点
const Offset petAvatarRibbonRPivot = Offset(628, 640);

/// 触摸命中区（画布坐标，比部件本体略放宽，方便小朋友点中）。
const Rect petAvatarEarLHit = Rect.fromLTRB(372, 0, 482, 128);
const Rect petAvatarEarRHit = Rect.fromLTRB(544, 0, 660, 128);
const Rect petAvatarHeadHit = Rect.fromLTRB(350, 0, 690, 322);
const Rect petAvatarRibbonLHit = Rect.fromLTRB(236, 632, 445, 922);
const Rect petAvatarRibbonRHit = Rect.fromLTRB(586, 632, 795, 922);

const String petAvatarBodyPart = '${petAvatarPartDir}pet_avatar_body.png';
const String petAvatarHeadPart = '${petAvatarPartDir}pet_avatar_head.png';
const String petAvatarEarLPart = '${petAvatarPartDir}pet_avatar_ear_l.png';
const String petAvatarEarRPart = '${petAvatarPartDir}pet_avatar_ear_r.png';
const String petAvatarEyeLPart = '${petAvatarPartDir}pet_avatar_eye_l.png';
const String petAvatarEyeRPart = '${petAvatarPartDir}pet_avatar_eye_r.png';
const String petAvatarRibbonLPart = '${petAvatarPartDir}pet_avatar_ribbon_l.png';
const String petAvatarRibbonRPart = '${petAvatarPartDir}pet_avatar_ribbon_r.png';
