import 'package:flutter/material.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/student_tab.dart';
import 'plan_tab.dart';

/// 学生端「提升」tab（2026-12-14 二次决策后改为直接铺计划内容）。
///
/// 原先这里是「运动 / 学习计划」两个入口组成的入口页。2026-12-14 虫子定为
/// **和原来的计划 tab 保持一样**：提升 tab 直接显示完整计划页
/// （今日打卡 / 朗读 / 听写 / 阅读 / 学习计划），少一次点击；运动作为唯一
/// 一个额外入口放在页顶（[PlanTab.showWorkoutEntry]）。
///
/// 🔴 单一真值仍在 [PlanTab]：所有打卡卡（DailyPracticeBlock 等）只在那一份里，
/// 这里不复制第二份，避免「提升页能点、计划页不能点」的规则漂移。
/// `/boost-plan` 单独进计划页时不带运动卡。
class BoostTab extends StatelessWidget {
  const BoostTab({super.key});

  @override
  Widget build(BuildContext context) => const PlanTab(showWorkoutEntry: true);
}

/// 「学习计划」入口页：`PlanTab` 本身是 `ListView`（没有 Scaffold），
/// 从其它地方进独立页面时补一层壳。内容一行不删，仍是原来那个 tab 组件。
class PlanEntryPage extends StatelessWidget {
  const PlanEntryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('学习计划')),
      body: const PlanTab(),
    );
  }
}

/// 通知里「运动 / 学习计划」两类都落在提升页（见 [studentTabIndexForNotification]）；
/// 这个下标供判据直接引用，避免页面里再写裸数字。
int get boostTabIndex => StudentTab.boost.index;
