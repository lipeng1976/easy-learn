import 'package:flutter/material.dart';

import '../models/notification_model.dart';

/// 学生端底部导航的**唯一真值**。
///
/// 2026-12-14 UI 调整（首页即作业 / 提升独立 tab / 学校收进我的）：
/// 旧的 6 个 tab 不是被删掉，而是重新归位。枚举的**顺序就是下标**，
/// `StudentController.currentTabIndex` 只认这里，别再在页面里写裸数字。
///
/// | 旧入口 | 新归属 | 说明 |
/// | --- | --- | --- |
/// | 作业 (0) | [StudentTab.homework] (0) | 仍为首页，且把「作业录入」提到第一屏 |
/// | 运动 (1) | [StudentTab.boost] (1) | 「提升」页里的「运动计划」入口 → `WorkoutTab` |
/// | 复习 (2) | [StudentTab.review] (2) | 不动，顶部加三步流程卡 |
/// | 计划 (3) | [StudentTab.boost] (1) | 「提升」页里的「学习计划」入口 → `PlanTab`，日常打卡卡仍在那里 |
/// | 心愿 (4) | [StudentTab.wish] (3) | 不动 |
/// | 班级/学校 (5) | [StudentTab.me] (4) | 低频，「我的」页里一个入口 → `/classroom` |
/// | 顶栏 伴学结伴 / 个人信息 / 使用帮助 / 伴学消息 | [StudentTab.me] (4) | 顶栏 5→2，四个图标收进「我的」页 |
///
/// 🔴 通知跳转（作业页的今日计划提示条同理）必须走 [studentTabIndexForNotification]
/// 或 `StudentTab.xxx.index`，因为「运动 / 学习计划」两类通知现在都落在提升页。
enum StudentTab {
  homework,
  boost,
  review,
  wish,
  me,
}

extension StudentTabX on StudentTab {
  String get label => switch (this) {
    StudentTab.homework => '作业',
    StudentTab.boost => '提升',
    StudentTab.review => '复习',
    StudentTab.wish => '心愿',
    StudentTab.me => '我的',
  };

  IconData get icon => switch (this) {
    StudentTab.homework => Icons.task_alt,
    StudentTab.boost => Icons.auto_awesome_outlined,
    StudentTab.review => Icons.menu_book,
    StudentTab.wish => Icons.favorite_border,
    StudentTab.me => Icons.person_outline,
  };

  /// 2026-12-15 学生端顶栏整体撤掉后暂无 UI 使用（当前 tab 由底栏高亮表达）；
  /// 保留供判据引用，别再把它当成「页面上会显示标题」的承诺。
  String get title => switch (this) {
    StudentTab.homework => '今天的作业',
    StudentTab.boost => '提升',
    StudentTab.review => '复习',
    StudentTab.wish => '心愿',
    StudentTab.me => '我的',
  };
}

/// 通知类型 → 首页 tab 下标的**单一真值**。
///
/// 原来在 `notifications_page.dart` 里硬编码 0..4（作业/运动/复习/计划/心愿），
/// 6→5 收敛后「运动」「学习计划」两个类型都落到 [StudentTab.boost]：
/// 提升页顶部有「运动计划 / 学习计划」两个入口，一次点击即到原来那一屏。
/// `relationship` / `dailyComment` / `system` 仍返回 null（只标已读），口径不变。
int? studentTabIndexForNotification(NotificationType type) => switch (type) {
  NotificationType.homework => StudentTab.homework.index,
  NotificationType.workout => StudentTab.boost.index,
  NotificationType.review => StudentTab.review.index,
  NotificationType.studyPlan => StudentTab.boost.index,
  NotificationType.wish => StudentTab.wish.index,
  _ => null,
};

/// 旧版「今日学习计划待打卡」提示条的下标目标。
/// 单独留一个名字，是为了让判据能直接盯住这处曾经写死 `3` 的跳转。
int get studentBoostTabIndex => StudentTab.boost.index;
