import 'package:flutter/material.dart';

/// 老师端一级入口的**单一真值**。
///
/// 老师刻意不复用家长骨架：他的 `visible_students` 为空，家长那一片
/// （作业 / 错题 / 打卡 / 照片）对他是空的。所以这里只有四页，顺序必须与
/// `TeacherHomePage.bottomNavigationBar.items` 和 `_buildTab()` 逐一对应。
///
/// 🔴 不要再在页面里写 `if (index == 1)` / `_tabIndex == 0` 这类裸下标：
/// 插一页就要三处一起改，漏一处就是「点了没反应」的静默失败。
enum TeacherTab { classroom, homework, notice, roster }

extension TeacherTabMeta on TeacherTab {
  String get label => switch (this) {
    TeacherTab.classroom => '班级',
    TeacherTab.homework => '作业检查',
    TeacherTab.notice => '公告',
    TeacherTab.roster => '花名册',
  };

  IconData get icon => switch (this) {
    TeacherTab.classroom => Icons.class_outlined,
    TeacherTab.homework => Icons.fact_check_outlined,
    TeacherTab.notice => Icons.campaign_outlined,
    TeacherTab.roster => Icons.people_outline,
  };
}
