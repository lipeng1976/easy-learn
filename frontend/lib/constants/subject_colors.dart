import 'package:flutter/material.dart';

import '../design/tokens.dart';

/// 学科配色：**同一门课在配置区、出题区、记录区、教师端必须是同一个颜色**。
///
/// 颜色只是第二重线索 —— 每块上都写着科目名（见 `SubjectBoard` 的注释：
/// 只靠底色区分，色弱的孩子和家长分不出来）。
///
/// 2026-12-14 视觉统一：色值搬进 `AppPalette`，这里只做转发。教师端此前
/// 另有一套 2026-12-02 的截图取样色，虫子确认那只是样例 —— 三端收敛到这一份。
const Map<String, Color> kSubjectColors = <String, Color>{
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

/// 未知科目（白名单外）给中性灰，不抛错 —— 老数据里可能有已下线的科目名。
Color subjectColor(String subject) =>
    kSubjectColors[subject] ?? kSubjectColors['其他']!;
