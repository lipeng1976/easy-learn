import '../design/tokens.dart';

/// 兼容层：原有常量名继续可用，但**色值只有 design/tokens.dart 一处定义**。
///
/// 2026-12-14 视觉统一：以前这里是 11 个裸色值，同时 `app.dart` 又用
/// `ColorScheme.fromSeed` 派生第二套，页面再手写第三套 —— 改主色要改三处。
/// 现在全部转发到 [AppPalette]，新增页面直接用 AppPalette / AppType。
class AppColors {
  const AppColors._();

  // ===== 品牌 / 语义填充色（图形、色条、浅底）=====
  static const primary = AppPalette.primary500;
  static const primaryDark = AppPalette.primary700;
  static const accent = AppPalette.accent;
  static const success = AppPalette.successFill;
  static const warning = AppPalette.warningFill;
  static const softWarning = AppPalette.softWarning;
  static const danger = AppPalette.dangerFill;

  // ===== 文字级语义色：AA 达标，小字不发虚 =====
  static const primaryText = AppPalette.primary600;
  static const successText = AppPalette.successText;
  static const warningText = AppPalette.warningText;
  static const dangerText = AppPalette.dangerText;

  // ===== 中性 / 表面 =====
  static const background = AppPalette.background;
  static const card = AppPalette.card;
  static const text = AppPalette.text;
  static const textMuted = AppPalette.textMuted;
  static const border = AppPalette.border;

  /// 计划页两个日常入口卡的边框色：朗读打卡 = 绿，听写 = 紫。
  ///
  /// 两块是同一类东西（今天要做的几分钟小事），但点进去是两条完全不同的
  /// 流程。之前都套默认灰边，只能靠读标题分辨；给各自一个固定色，
  /// 家长和孩子扫一眼就知道哪个是「读一段」，哪个是「听写」。
  static const readAloud = AppPalette.successFill;
  static const dictation = AppPalette.dictation;

  // ===== 业务浅底 / 深墨：裸 hex 的单一落点 =====
  static const warningSurface = AppPalette.warningSurface;
  static const warningInk = AppPalette.warningInk;
  static const neutralSurface = AppPalette.neutralSurface;
  static const neutralBorder = AppPalette.neutralBorder;
  static const darkInk = AppPalette.darkInk;
  static const linkBlue = AppPalette.linkBlue;
  static const coolSurface = AppPalette.coolSurface;
  static const violet = AppPalette.violet;
  static const biology = AppPalette.biology;
  static const gradientBlue = AppPalette.gradientBlue;
  static const timerIdleBg = AppPalette.timerIdleBg;

  // ===== 教师端 / 花名册：从页面自造色板转来 =====
  static const teacherPageBg = AppPalette.teacherPageBg;
  static const teacherPanelBg = AppPalette.teacherPanelBg;
  static const teacherPanelBorder = AppPalette.teacherPanelBorder;
  static const teacherSubjBorder = AppPalette.teacherSubjBorder;
  static const teacherDivider = AppPalette.teacherDivider;
  static const teacherRed = AppPalette.teacherRed;
  static const teacherGreen = AppPalette.teacherGreen;
  static const teacherTan = AppPalette.teacherTan;
  static const teacherCardBlueBg = AppPalette.teacherCardBlueBg;
  static const teacherCardBlueBorder = AppPalette.teacherCardBlueBorder;
  static const teacherCardRedBg = AppPalette.teacherCardRedBg;
  static const teacherCardRedBorder = AppPalette.teacherCardRedBorder;
  static const teacherCardGreenBg = AppPalette.teacherCardGreenBg;
  static const teacherCardGreenBorder = AppPalette.teacherCardGreenBorder;
  static const teacherCardTanBg = AppPalette.teacherCardTanBg;
  static const teacherCardTanBorder = AppPalette.teacherCardTanBorder;
  static const rosterBoyBg = AppPalette.rosterBoyBg;
  static const rosterGirlBg = AppPalette.rosterGirlBg;
  static const rosterUnknownBg = AppPalette.rosterUnknownBg;
}
