import 'package:flutter/material.dart';

/// 视觉设计令牌 —— 全 app 的唯一真值（2026-12-14）。
///
/// 规格来源：`伴学APP-全局界面设计方案.html` §01「单一真值」与 §04 对比度实测。
/// 🔴 一个语义只许一个词、词只许一处定义：页面里不再出现裸 `fontSize: 13`、
/// 裸 `Color(0xFF...)`、裸 `BorderRadius.circular(7)`。要改视觉只改这里。
///
/// ## 为什么文字色和填充色必须分开
///
/// 规格实测白底对比度：`#4D7CFE` 3.73:1、`#34C759` 2.22:1、`#FFB020` 1.83:1、
/// `#ED6A5A` 3.08:1，写小字全部不达 WCAG AA 4.5:1。所以每个语义色都有两档：
/// `xxxText` 才准用在文字，`xxxFill` 只准用在图标 / 色条 / 浅底 —— 二者值不同，
/// 混用就会让「待打卡」「答错」这类关键状态发虚。
class AppPalette {
  const AppPalette._();

  // ===== 品牌色阶：#4D7CFE 只做图形，不做文字 =====
  static const primary50 = Color(0xFFEAF0FE); // 浅底 / 选中态
  static const primary100 = Color(0xFFC8D8FA); // 品牌边框 / 分隔
  static const primary300 = Color(0xFF7BA0FF); // 暗色主题主色
  static const primary500 = Color(0xFF4D7CFE); // 品牌识别：图形 / 进度
  static const primary600 = Color(0xFF3B66E0); // 主行动文字级 5.04:1
  static const primary700 = Color(0xFF2F5DEB); // 按下 / 悬停

  // ===== 语义填充色：图标 / 色条 / 状态点，禁止写正文 =====
  static const successFill = Color(0xFF34C759);
  static const warningFill = Color(0xFFFFB020);
  static const dangerFill = Color(0xFFED6A5A);

  // ===== 语义文字色：AA 达标，小字也看得清 =====
  static const successText = Color(0xFF137A3D); // 5.41:1
  static const warningText = Color(0xFF996400); // 5.03:1
  static const dangerText = Color(0xFFC0392B); // 5.44:1

  // ===== 中性色阶：正文 / 次要文字保留原锚点（14.68 / 4.83:1）=====
  static const background = Color(0xFFF6F7FB); // 中性底，不再偏蓝
  static const card = Colors.white;
  static const text = Color(0xFF1F2937);
  static const textMuted = Color(0xFF6B7280);
  static const border = Color(0xFFE5E7EB); // 通用边线
  static const divider = Color(0xFFF0F1F5);

  // ===== 业务语义色：仍只有一个定义处，避免 AppColors 与这里各写一遍 =====
  static const accent = Color(0xFF36CFC9);
  static const softWarning = Color(0xFFFFF3D6);
  static const dictation = Color(0xFF8E5BD4);

  // ===== 业务浅底 / 深墨：多处复用，收在这里不再各写一遍 =====
  static const warningSurface = Color(0xFFFFF6E5); // AI 降级横幅底
  static const warningInk = Color(0xFF8A5A00); // 降级横幅文字
  static const neutralSurface = Color(0xFFF4F2FB); // 中性浅底
  static const neutralBorder = Color(0xFFE3E1EA); // 中性浅底边线
  static const darkInk = Color(0xFF1A1D26); // 深色文字 / 面板
  static const linkBlue = Color(0xFF1E70EA); // 链接蓝
  static const coolSurface = Color(0xFFEEF3FF); // 公式 / 图形浅底
  static const violet = Color(0xFF7C5CFF); // 概念训练强调色
  static const biology = Color(0xFF97C459); // 生物学科色 / 运动绿
  static const gradientBlue = Color(0xFF6C8FE8); // 概览卡渐变副色
  static const timerIdleBg = Color(0xFFF8FAFF); // 计时入口未计时底

  // ===== 教师端色板：原来在 teacher_home_page 顶部自造一套，统一转发 =====
  static const teacherPageBg = Color(0xFFF3F5FD);
  static const teacherPanelBg = neutralSurface;
  static const teacherPanelBorder = neutralBorder;
  static const teacherSubjBorder = Color(0xFFE8E6EF);
  static const teacherDivider = Color(0xFFD9D7E2);
  static const teacherRed = Color(0xFFD5592F);
  static const teacherGreen = Color(0xFF5F9818);
  static const teacherTan = Color(0xFFAE7515);
  static const teacherCardBlueBg = Color(0xFFCEDFFC);
  static const teacherCardBlueBorder = Color(0xFF7FA4DA);
  static const teacherCardRedBg = Color(0xFFF0DAD9);
  static const teacherCardRedBorder = Color(0xFFD9A49F);
  static const teacherCardGreenBg = Color(0xFFDBE5D6);
  static const teacherCardGreenBorder = Color(0xFFA3B994);
  static const teacherCardTanBg = Color(0xFFE9DED2);
  static const teacherCardTanBorder = Color(0xFFC1AD92);

  // ===== 学科色：唯一真值，10 科值与规格 §01 一致 =====
  //
  // 2026-12-14 统一：教师端 2026-12-02 那套截图取样色只是样例，不是第二套
  // 真值（虫子明确纠正）。三端都从这里取色，kSubjectColors 只是转发层。
  static const subjectChinese = Color(0xFFD85A30);
  static const subjectMath = Color(0xFF1F6FEB);
  static const subjectEnglish = Color(0xFF639922);
  static const subjectPhysics = Color(0xFF7F77DD);
  static const subjectChemistry = Color(0xFF1D9E75);
  static const subjectBiology = Color(0xFF97C459);
  static const subjectHistory = Color(0xFFBA7517);
  static const subjectGeography = Color(0xFF0F6E56);
  static const subjectPolitics = Color(0xFFA32D2D);
  static const subjectOther = Color(0xFF888780);

  // ===== 花名册 / 计时器专用底色：不进通用阶梯 =====
  // 2026-12-16 虫子改色：男生浅绿 → 浅蓝，女生浅粉 → 浅红；未填中性灰不动。
  // 这里是一份真值，`AppColors` 只是转发层，老师端与学生端经
  // `rosterCellBackground()` 同时生效（两端共用 roster_table.dart）。
  static const rosterBoyBg = Color(0xFFE3EFFB);
  static const rosterGirlBg = Color(0xFFFBE7E7);
  static const rosterUnknownBg = Color(0xFFECEEF4);
}

/// 8 级字阶 + 计时器专用档。
///
/// 现状 19 种字号（11.5 / 12.5 / 13.5 / 14.5 …）收敛到这里。
/// `height` 用规格给的行高 / 本档字号，Flutter 的 height 是倍数。
class AppType {
  const AppType._();

  static const double captionSize = 11; // 时间戳 / 脚注 / 角标
  static const double labelSize = 12; // 辅助说明 / 徽标
  static const double bodySize = 14; // 正文 / 题干
  static const double titleSize = 18; // 分区标题 / 卡片标题
  static const double headlineSize = 24; // 页面标题
  static const double displaySize = 32; // 得分 / 进度数字
  static const double timerSize = 40; // 计时器专用，规格明确保留

  static const TextStyle caption = TextStyle(
    fontSize: captionSize,
    height: 16 / captionSize,
    fontWeight: FontWeight.w400,
  );
  static const TextStyle label = TextStyle(
    fontSize: labelSize,
    height: 18 / labelSize,
    fontWeight: FontWeight.w500,
  );
  static const TextStyle body = TextStyle(
    fontSize: bodySize,
    height: 22 / bodySize,
    fontWeight: FontWeight.w400,
  );
  static const TextStyle bodyStrong = TextStyle(
    fontSize: bodySize,
    height: 22 / bodySize,
    fontWeight: FontWeight.w600,
  );
  static const TextStyle title = TextStyle(
    fontSize: titleSize,
    height: 26 / titleSize,
    fontWeight: FontWeight.w600,
  );
  static const TextStyle headline = TextStyle(
    fontSize: headlineSize,
    height: 32 / headlineSize,
    fontWeight: FontWeight.w700,
  );
  static const TextStyle display = TextStyle(
    fontSize: displaySize,
    height: 40 / displaySize,
    fontWeight: FontWeight.w700,
  );
}

/// 4pt 基数的 8 级间距：页面边距 16、卡片内边距 16、卡片间距 12、分区间距 24。
class AppSpace {
  const AppSpace._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 40;
}

/// 5 级圆角。999 是胶囊（状态徽标 / 按钮），不是「第 6 级随便取的数」。
class AppRadius {
  const AppRadius._();

  static const double sm = 8; // 小徽标
  static const double md = 12; // 按钮 / 输入
  static const double lg = 16; // 卡片默认
  static const double xl = 20; // 弹层
  static const double pill = 999;
}

/// 3 级阴影。规格明确不用 blur / 大渐变（容器渲染成本）。
class AppShadow {
  const AppShadow._();

  static const List<BoxShadow> card = [
    BoxShadow(
      color: Color(0x0A101860),
      blurRadius: 2,
      offset: Offset(0, 1),
    ),
  ];
  static const List<BoxShadow> raised = [
    BoxShadow(
      color: Color(0x14101860),
      blurRadius: 12,
      offset: Offset(0, 4),
    ),
  ];
  static const List<BoxShadow> dialog = [
    BoxShadow(
      color: Color(0x1F101860),
      blurRadius: 32,
      offset: Offset(0, 12),
    ),
  ];
}

/// 3 档动效，统一 easeOutCubic；尊重系统减弱动效由 ThemeData 侧处理。
class AppMotion {
  const AppMotion._();

  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 250);
  static const Duration slow = Duration(milliseconds: 400);
  static const Curve curve = Curves.easeOutCubic;
}
