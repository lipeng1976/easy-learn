import 'dart:io';
import 'dart:math' as math;

import 'package:easy_learn_app/constants/subject_colors.dart';
import 'package:easy_learn_app/design/app_theme.dart';
import 'package:easy_learn_app/design/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-14 视觉统一的判据。
///
/// 规格页早就写好 8 级字阶 / 5 级圆角 / AA 色板，但 Flutter 端一行没落地：
/// 实测 19 种字号 933 处、61 种 hex 97 处、19 种圆角。这个测试守住两件事：
/// ① 页面不许再写裸数值（否则 token 名义上存在、实际继续漂移）；
/// ② 文字级语义色真的达到 WCAG AA —— 不是「看起来挺深」就算达标。
///
/// 判据分两层：静态扫描盯「规则没被搬到别处再写一遍」，真跑算对比度与主题对象，
/// 防止把 token 文件建起来却没人用的假绿。
String read(String p) => File(p).readAsStringSync();

/// 只取代码行：注释里提到旧写法不该假红。
String codeOnly(String src) => src
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

List<String> dartFiles() {
  final root = Directory('lib');
  return root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) => f.path.replaceAll('\\', '/'))
      .toList();
}

/// 规格明确不参与 UI token 的例外：
/// - design/ 是 token 定义本身；
/// - subject_colors.dart 的学科色值虫子已调过，规格说值不动；
/// - focus_timer_page.dart 的深色计时器是独立场景（规格只保留 40 号字档）；
/// - PDF 用 pdf 包自己的排版体系，不跟 UI 字阶混；
/// - lib/pet/ 是宠物模块，走 `lib/pet/theme/pet_theme.dart` 自己的
///   PetType / PetRadius / PetTheme 色板（见其类注释）。豁免的理由与
///   focus_timer 同构：儿童向的 9~18 号字与 ≥56dp 触控在
///   AppType（11/12/14/18/24/32）里对不上档，硬套会改变视觉。
///   ⚠️ 豁免的是「不跟主工程档位」，不是「可以随便写裸值」——
///   裸值仍收在 pet_theme.dart 一处，见下方『宠物模块』分组判据。
bool isExempt(String path) =>
    path.startsWith('lib/design/') ||
    path.startsWith('lib/pet/') ||
    path == 'lib/constants/subject_colors.dart' ||
    path == 'lib/pages/student/focus_timer_page.dart' ||
    path == 'lib/services/review_paper_pdf.dart';

/// `lib/pet/` 的裸值真值清单。
///
/// 主工程扫全 `lib/` 时，pet 目录整体豁免 —— 但豁免只免「跟主工程
/// 档位对不上」这件事，不免「同一个值在 pet 内部长第二份」。
/// 所以这里反向断言：pet 的六个页面/组件文件里，
/// 裸 fontSize / 裸 hex / 裸圆角必须是 0，值只允许出现在
/// `lib/pet/theme/pet_theme.dart`。否则主工程那条判据在 pet 里
/// 名义上豁免、实际继续漂移 —— 正是它要防的那种假绿。
List<String> petUiFiles() => dartFiles()
    .where((p) => p.startsWith('lib/pet/'))
    .where((p) => !p.endsWith('theme/pet_theme.dart'))
    .toList();

// Flutter 新版 Color.r/g/b 已经是 0..1 的 double，不再是 0..255 的 int。
double _channel(double s) {
  return s <= 0.03928
      ? s / 12.92
      : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
}

double luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

/// WCAG 相对亮度对比度。
double contrast(Color a, Color b) {
  final l1 = luminance(a);
  final l2 = luminance(b);
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 < l2 ? l1 : l2;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('静态判据：规则只有一处', () {
    test('页面里没有裸字号 / 裸 hex / 裸圆角', () {
      final badFontSize = <String>[];
      final badHex = <String>[];
      final badRadius = <String>[];
      for (final path in dartFiles()) {
        if (isExempt(path)) continue;
        final src = read(path);
        if (RegExp(r'fontSize\s*:\s*\d').hasMatch(src)) badFontSize.add(path);
        if (RegExp(r'Color\(0xFF[0-9A-Fa-f]{6}\)').hasMatch(src)) {
          badHex.add(path);
        }
        if (RegExp(r'BorderRadius\.circular\(\d+\)').hasMatch(src)) {
          badRadius.add(path);
        }
      }
      expect(badFontSize, isEmpty,
          reason: '字号只能走 AppType；裸写会重新长出 11.5/13.5 这种小数档: $badFontSize');
      expect(badHex, isEmpty,
          reason: '色值只能走 AppPalette；裸 hex 会重新长出第二套色板: $badHex');
      expect(badRadius, isEmpty,
          reason: '圆角只能走 AppRadius 五级: $badRadius');
    });

    test('宠物模块的裸值只长在 pet_theme.dart 一处', () {
      // 反向判据：lib/pet/ 被上面的 isExempt 豁免了主工程档位，
      // 但豁免不等于放开手。同一个裸值在 pet 内部长第二份，
      // 就是这条判据要拦的假绿。
      final badFontSize = <String>[];
      final badHex = <String>[];
      final badRadius = <String>[];
      for (final path in petUiFiles()) {
        final src = read(path);
        if (RegExp(r'fontSize\s*:\s*\d').hasMatch(src)) badFontSize.add(path);
        if (RegExp(r'Color\(0xFF[0-9A-Fa-f]{6}\)').hasMatch(src)) {
          badHex.add(path);
        }
        if (RegExp(r'BorderRadius\.circular\(\d+\)').hasMatch(src)) {
          badRadius.add(path);
        }
      }
      expect(badFontSize, isEmpty,
          reason: '宠物字号只能走 PetType：$badFontSize');
      expect(badHex, isEmpty,
          reason: '宠物色值只能走 PetTheme：$badHex');
      expect(badRadius, isEmpty,
          reason: '宠物圆角只能走 PetRadius：$badRadius');
      // 正面：真值文件必须自己带着这三套档位，否则上面三条恒真。
      final theme = read('lib/pet/theme/pet_theme.dart');
      expect(RegExp(r'fontSize\s*:\s*\d').hasMatch(theme), isFalse);
      expect(theme.contains('class PetType'), isTrue);
      expect(theme.contains('class PetRadius'), isTrue);
      expect(theme.contains('Color(0xFF'), isTrue);
    });

    test('AppColors 是转发层，不自带色值', () {
      final src = read('lib/constants/app_colors.dart');
      expect(RegExp(r'Color\(0xFF[0-9A-Fa-f]{6}\)').hasMatch(src), isFalse,
          reason: '兼容层若再写裸色值，AppPalette 改了这里不跟着变');
      expect(src.contains('AppPalette.'), isTrue);
    });

    test('app.dart 用显式主题，不再 fromSeed 派生第二套色', () {
      final src = codeOnly(read('lib/app.dart'));
      expect(src.contains('AppTheme.light'), isTrue);
      expect(src.contains('AppTheme.dark'), isTrue);
      expect(src.contains('ColorScheme.fromSeed'), isFalse,
          reason: 'fromSeed 派生色和显式色板会同时存在两个答案');
      expect(RegExp(r'Color\(0xFF[0-9A-Fa-f]{6}\)').hasMatch(src), isFalse);
    });

    test('学科色只有一套，教师端不再另立样例色板', () {
      final src = codeOnly(read('lib/pages/teacher/teacher_home_page.dart'));
      expect(src.contains('const _subjectSwatches = kSubjectColors'), isTrue,
          reason: '教师端必须复用全局学科色，不能自带一套截图取样值');
      expect(src.contains('teacherSubject'), isFalse,
          reason: '样例色板 token 必须撤干净，否则第二套真值还在');
      expect(read('lib/constants/subject_colors.dart').contains('AppPalette.'),
          isTrue,
          reason: 'kSubjectColors 只做转发，值不在页面里另写');
    });

    test('作业与提升的区块标题共用 title 档', () {
      final homework = read('lib/pages/student/tabs/homework_tab.dart');
      final plan = read('lib/pages/student/tabs/plan_tab.dart');
      expect(homework.contains('AppType.titleSize'), isTrue,
          reason: '作业页主卡标题要走 title 档');
      expect(plan.contains('AppType.titleSize'), isTrue,
          reason: '提升页学习计划 / 运动计划标题要走同一档');
      expect(RegExp(r"fontSize\s*:\s*(14|16|22)\b").hasMatch(homework), isFalse);
      expect(RegExp(r"fontSize\s*:\s*(14|16|22)\b").hasMatch(plan), isFalse);
    });
  });

  group('真跑判据：不是看起来对', () {
    test('10 科色值与 token 一一对应，未知科目回落中性灰', () {
      final expected = <String, Color>{
        '语文': AppPalette.subjectChinese,
        '数学': AppPalette.subjectMath,
        '英语': AppPalette.subjectEnglish,
        '物理': AppPalette.subjectPhysics,
        '化学': AppPalette.subjectChemistry,
        '生物': AppPalette.subjectBiology,
        '历史': AppPalette.subjectHistory,
        '地理': AppPalette.subjectGeography,
        '政治': AppPalette.subjectPolitics,
        '其他': AppPalette.subjectOther,
      };
      expect(kSubjectColors.length, expected.length);
      for (final entry in expected.entries) {
        expect(kSubjectColors[entry.key], entry.value,
            reason: '${entry.key} 的色值必须来自唯一真值');
      }
      expect(subjectColor('已下线的科'), AppPalette.subjectOther);
    });

    test('文字级语义色全部达 WCAG AA 4.5:1', () {
      final pairs = <(String, Color)>[
        ('主色文字', AppPalette.primary600),
        ('成功文字', AppPalette.successText),
        ('警告文字', AppPalette.warningText),
        ('危险文字', AppPalette.dangerText),
        ('次要文字', AppPalette.textMuted),
      ];
      for (final (name, color) in pairs) {
        final ratio = contrast(color, Colors.white);
        expect(ratio, greaterThanOrEqualTo(4.5),
            reason: '$name 对比度 $ratio 不达 AA，小字会发虚');
      }
      // 反面：品牌填充色写正文确实不达标 —— 证明这个判据不是恒真。
      expect(contrast(AppPalette.primary500, Colors.white), lessThan(4.5));
      expect(contrast(AppPalette.successFill, Colors.white), lessThan(4.5));
    });

    test('主题对象真的接上 token', () {
      final light = AppTheme.light;
      expect(light.scaffoldBackgroundColor, AppPalette.background);
      expect(light.colorScheme.primary, AppPalette.primary600);
      expect(light.textTheme.bodyMedium?.fontSize, AppType.bodySize);
      expect(light.textTheme.headlineSmall?.fontSize, AppType.headlineSize);
      expect(light.appBarTheme.backgroundColor, AppPalette.card);
      expect(AppTheme.dark.colorScheme.brightness, Brightness.dark);
    });

    testWidgets('8 级字阶常量值符合规格', (tester) async {
      expect(AppType.caption.fontSize, 11);
      expect(AppType.label.fontSize, 12);
      expect(AppType.body.fontSize, 14);
      expect(AppType.title.fontSize, 18);
      expect(AppType.headline.fontSize, 24);
      expect(AppType.display.fontSize, 32);
      expect(AppType.bodyStrong.fontWeight, FontWeight.w600);
    });
  });
}
