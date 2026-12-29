import 'package:flutter/material.dart';

/// §3.2 配色：延续立绘的暖色土猫系。
/// 全页饱和度中低、明度中高——精致感来自低饱和底 + 高饱和角色。
///
/// 这是**宠物页专属**的独立视觉体系，与主工程 AppColors 并存：
/// 主工程页面用 AppColors，宠物三页（领养/主页/必杀技）用本主题。
/// 不合并的理由与宠物页不借用主工程卡片样式相同 —— 两套色板
/// 各自演化不会互相带偏；合并了才会出现「改了主工程色，宠物页跟着变色」。
///
/// ## 与主工程 `lib/design/tokens.dart` 的关系
///
/// 主工程有一条静态判据（`test/design_tokens_test.dart`）扫全 `lib/`：
/// 页面里不许再写裸 `fontSize:` / 裸 `Color(0xFF…)` / 裸
/// `BorderRadius.circular(…)`，否则第二套真值会长出来。
/// 本目录整体豁免（判据见该测试的 `isExempt`），但豁免的边界是
/// **「值只在 pet/ 内部出现一次」**，不是「pet 目录随便写」：
/// 裸值一律收进本文件的 [PetType] / [PetRadius]，与主工程
/// 「一个语义只许一处定义」同构。区别只在于宠物有自己的档位 ——
/// `AppType` 是 11/12/14/18/24/32，宠物排版用的是 9~18 与儿童触控
/// ≥56dp，硬套主工程档位会把立绘旁的说明文字挤掉。
class PetTheme {
  static const Color bgTop = Color(0xFFFFF6E8);
  static const Color bgBottom = Color(0xFFFFE8CC);
  static const Color accent = Color(0xFFE8963C); // 蜜橙：按钮 / 积分
  static const Color moodRed = Color(0xFFF26D6D); // 暖红：心情条
  static const Color intimacyPink = Color(0xFFF7A8B8); // 粉：亲密度条
  static const Color textMain = Color(0xFF4A3B2A); // 深棕，禁纯黑
  static const Color textSub = Color(0xFF7A6A56);
  static const Color cardWhite = Color(0xFFFDF9F3);
  static const Color iceAccent = Color(0xFF7FC4E8); // 冰雪形态角标
  static const Color disabled = Color(0xFFD9CEC0);

  // ===== 散落色收敛：这三处原本在多个文件各写一遍同一串 hex =====
  static const Color fishBlue = Color(0xFF6FB3D9); // 鱼干币：跨三页共用，只许这一处
  static const Color sadMood = Color(0xFF9C8FB0); // 委屈灰紫：心情点第三态
  static const Color dividerWarm = Color(0xFFF0E4D4); // 暖色分隔线

  // ===== 结算爬出弹层：按成绩分档的醒目话框与文字色 =====
  static const Color tonePraise = Color(0xFFE67700); // 全对崇拜：暖金橙
  static const Color toneCareful = Color(0xFF0C8A93); // 错 1-2 提醒：湖青
  static const Color toneStrict = Color(0xFFDC3545); // 错 ≥3 批评：醒目红
  static const Color bubblePraiseBg = Color(0xFFFFF1D4); // 崇拜话框底
  static const Color bubbleCarefulBg = Color(0xFFE0F6F6); // 提醒话框底
  static const Color bubbleStrictBg = Color(0xFFFFE4E4); // 批评话框底
  static const Color entryGradientStart = Color(0xFFFFF0DA); // 入口卡渐变起点
  static const Color entryGradientEnd = Color(0xFFFFE1BE); // 入口卡渐变终点

  // ===== §8.4 视频播放器 / 白闪过场的暗场专属色 =====
  static const Color stageScrim = Color(0xFF1D2C3A); // 占位播放器的遮罩底
  static const Color stageGradTop = Color(0xFF243B53); // 暗场渐变起
  static const Color stageGradBottom = Color(0xFF132636); // 暗场渐变止
  static const Color stageIceText = Color(0xFF9ED7F5); // 冰雪形态角标文字
  static const Color stageHintText = Color(0xFFCFE6F2); // 暗场说明文字

  static const double minTapTarget = 56.0; // §3.1 儿童触控 ≥56dp

  /// 萌宠台词字体（站酷快乐体，圆润俏皮，贴合漫画气泡）。只给宠物
  /// 说出来的话用，页面标题/按钮仍用系统默认字体。
  static const String bubbleFont = 'ZCOOLKuaiLe';

  static BoxDecoration warmCard({double radius = 16}) => BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: accent.withValues(alpha: 0.22)),
      );

  static LinearGradient pageGradient() => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [bgTop, bgBottom],
      );
}

/// 宠物排版档位。与主工程 `AppType` 并存，理由见 [PetTheme] 的注释。
///
/// 每一档都在真实页面里有对应位置，没有「先备着」的空档：
/// - `micro` 换装卡价格 / 冰雪形态角标；
/// - `tiny` 陪伴条脚注 / 兑换结果行；
/// - `caption` 状态条标签 / 台词气泡脚注；
/// - `label` 辅助说明 / 次级按钮；
/// - `body` 台词正文 / 食物清单 / 顶栏余额；
/// - `strong` 卡片标题 / 入口卡主标题；
/// - `heading` 分区标题 / 输入框文字；
/// - `title` 弹层标题 / 顶栏宠物名；
/// - `screenTitle` 顶栏页面标题；
/// - `feature` 入口卡主标题 / 白闪过场主文案。
class PetType {
  const PetType._();

  static const double micro = 9;
  static const double tiny = 10;
  static const double caption = 11;
  static const double label = 12;
  static const double body = 13;
  static const double strong = 14;
  static const double heading = 15;
  static const double title = 17;
  static const double screenTitle = 18;

  /// 16 号只出现在两处：入口卡主标题（宿主是个人信息页，
  /// 卡片标题必须比页内其他卡重一档）与白闪过场的主文案。
  static const double feature = 16;
}

/// 宠物圆角档位。与主工程 `AppRadius`（8/12/16/20/999）并存。
///
/// 宠物页的卡片、气泡、输入框统一 14（比主工程卡片默认 16 更圆一点，
/// 儿童向的柔和感），12 用于输入框与技能按钮，22 是底部托盘/弹层，
/// 20 是弹窗，18 是大按钮，32 是立绘地台占位圆，6 是行内小角标，
/// 2 是进度条。每一档都有实际使用者，不是凑数。
class PetRadius {
  const PetRadius._();

  static const double tag = 6; // 行内小角标（冰雪形态 / 待导入）
  static const double bar = 2; // 播放器假进度条
  static const double field = 12; // 输入框 / 技能按钮
  static const double card = 14; // 卡片 / 气泡 / 提示条（宠物页默认）
  static const double bigButton = 18; // 领养页主按钮
  static const double dialog = 20; // 命名弹窗
  static const double tray = 22; // 底部托盘 / 食物弹层 / 播放器
  static const double pedestal = 32; // 立绘地台柔光占位
}
