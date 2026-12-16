import 'package:flutter/material.dart';

/// 老师端一级入口的**单一真值**。
///
/// 老师刻意不复用家长骨架：他的 `visible_students` 为空，家长那一片
/// （作业 / 错题 / 打卡 / 照片）对他是空的。所以这里只有五页，顺序必须与
/// `TeacherHomePage.bottomNavigationBar.items` 和 `_buildTab()` 逐一对应。
///
/// 2026-12-16 加第五页「我的」：老师端此前没有这一页，常驻班级条
/// `TeacherContextBar` 上挂着「使用帮助 / 个人信息」两个 IconButton ——
/// 那是 12-15 撤顶栏时的临时落点（那时老师没有「我的」tab）。
/// 现在与家长端、学生端对齐：底栏第五个一级入口就是「我的」，
/// 那两个入口迁进去，班级条只剩纯班级上下文。
///
/// 🔴 不要再在页面里写 `if (index == 1)` / `_tabIndex == 0` 这类裸下标：
/// 插一页就要三处一起改，漏一处就是「点了没反应」的静默失败。
enum TeacherTab { classroom, homework, notice, roster, me }

extension TeacherTabMeta on TeacherTab {
  String get label => switch (this) {
    TeacherTab.classroom => '班级',
    TeacherTab.homework => '作业检查',
    TeacherTab.notice => '公告',
    TeacherTab.roster => '花名册',
    TeacherTab.me => '我的',
  };

  IconData get icon => switch (this) {
    TeacherTab.classroom => Icons.class_outlined,
    TeacherTab.homework => Icons.fact_check_outlined,
    TeacherTab.notice => Icons.campaign_outlined,
    TeacherTab.roster => Icons.people_outline,
    TeacherTab.me => Icons.person_outline,
  };
}