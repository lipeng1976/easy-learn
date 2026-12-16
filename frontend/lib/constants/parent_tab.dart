import 'package:flutter/material.dart';

import '../models/notification_model.dart';

/// 家长端底部导航的**唯一真值**。
///
/// 2026-12-14 UI 调整：5→4（概览 / 计划 / 复习 / 激励）。
/// 原来「心愿」与「积分」是两个一级 tab，但它们是同一个闭环的两端 ——
/// 心愿定价、申请、兑现都要看余额，分两屏家长就得反复来回切。
/// 现在合成「激励」一页，页内两态由 [IncentivePanel] 决定，
/// 原来的 `WishesParentTab` / `PointsTab` 组件一行未删。
///
/// 2026-12-14 追加第五页「我的」：原来头像下拉里的五项（个人信息 / 设置 /
/// 伴学绑定 / 伴学消息 / 使用帮助）落到这一页，和学生端第五个 tab 对齐。
/// 加页只动枚举与 `pages` 两处；通知跳转仍走 [parentTabForNotification]，
/// 原来四类通知的落点一个不变（没有通知会落到「我的」）。
///
/// 2026-12-16：第二个 tab 的显示名「计划」→「提升」，与学生端一致
/// （学生端 12-14 已把「计划 / 运动」合并成「提升」）。只改 [ParentTabX.label]
/// 与 [ParentTabX.title]，枚举名 `plans`、通知落点、页面组件一律不动。
///
/// 枚举顺序就是下标，`ParentController.currentTab` 只认这里。
enum ParentTab { overview, plans, review, incentive, me }

/// 「激励」页内的两态。做成真值而不是页面 `setState` 里的私有 enum，
/// 是为了让「点心愿通知要直接落在心愿那一态」有落点 ——
/// 只切到激励页却停在积分态，家长还是看不到要处理的事。
enum IncentivePanel { wishes, points }

extension ParentTabX on ParentTab {
  String get label => switch (this) {
    ParentTab.overview => '概览',
    ParentTab.plans => '提升',
    ParentTab.review => '复习',
    ParentTab.incentive => '激励',
    ParentTab.me => '我的',
  };

  IconData get icon => switch (this) {
    ParentTab.overview => Icons.dashboard_outlined,
    ParentTab.plans => Icons.fact_check_outlined,
    ParentTab.review => Icons.library_books_outlined,
    ParentTab.incentive => Icons.card_giftcard_outlined,
    ParentTab.me => Icons.person_outline,
  };

  /// 顶栏标题：不再用含糊的「首页」，直接说这一屏是什么。
  String get title => switch (this) {
    ParentTab.overview => '孩子概览',
    ParentTab.plans => '提升',
    ParentTab.review => '复习',
    ParentTab.incentive => '激励',
    ParentTab.me => '我的',
  };
}

/// 通知类型 → 家长端 tab 的**单一真值**。
///
/// 5→4 之前 `wish` 单独落在 `wishes` 页；现在心愿与积分合成「激励」，
/// 两态都由 [IncentivePanel] 指定（见 `notifications_page.dart`）。
/// `dailyComment` / `relationship` / `system` 仍返回 null（只标已读）。
ParentTab? parentTabForNotification(NotificationType type) => switch (type) {
  NotificationType.homework => ParentTab.overview,
  NotificationType.studyPlan => ParentTab.plans,
  NotificationType.review => ParentTab.review,
  NotificationType.wish => ParentTab.incentive,
  _ => null,
};
