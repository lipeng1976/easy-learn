import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/student_tab.dart';
import 'plan_tab.dart';

/// 学生端「提升」tab（2026-12-14 新增）。
///
/// 原来的「运动」与「计划」两个一级 tab 合并到这里，但**两页本身一行没删**：
/// 这里只做入口，点进去仍是完整的 `WorkoutTab` / `PlanTab`。
/// 之所以不把两页内嵌成分段、也不把 `DailyPracticeBlock` 等打卡卡复制一份过来，
/// 是因为那些卡内部各自带着出题 / 判分 / 能力开关的判断 —— 复制入口等于
/// 复制规则，早晚漂成「提升页能点、计划页不能点」。单一真值留在原页。
///
/// 页顶写清「可选」，不写「还剩 N 件」：这一区是家长给的加油包，
/// 不是学校作业那样的必做清单。
class BoostTab extends StatelessWidget {
  const BoostTab({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.18)),
          ),
          child: const Row(
            children: [
              Icon(Icons.spa_outlined, color: AppColors.primary, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  '这些是额外练习，不是今天必须做完的',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _sectionLabel('爸妈布置的计划', '运动和计划的入口'),
        const SizedBox(height: 10),
        _EntryRow(
          icon: Icons.directions_run,
          color: const Color(0xFF97C459),
          title: '运动计划',
          subtitle: '每天的运动安排与完成打卡',
          onTap: () => Get.toNamed('/boost-workout'),
        ),
        const SizedBox(height: 10),
        _EntryRow(
          icon: Icons.fact_check,
          color: AppColors.primary,
          title: '学习计划',
          subtitle: '长期计划 · 今日打卡 · 概念训练 · 英文阅读 · 朗读 · 听写 · 单词',
          onTap: () => Get.toNamed('/boost-plan'),
        ),
        const SizedBox(height: 18),
        _sectionLabel('待定的关联', '不假装已实现'),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.event_note_outlined,
                      size: 18, color: AppColors.textMuted),
                  SizedBox(width: 8),
                  Text('学习计划 · 布置阅读',
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700)),
                  Spacer(),
                  Text('未关联',
                      style: TextStyle(fontSize: 11, color: AppColors.warning,
                          fontWeight: FontWeight.w700)),
                ],
              ),
              SizedBox(height: 8),
              Text(
                '目前只是计划文本，还没有与已有的英文阅读打卡关联。'
                '映射规则定下来之前不做自动关联，也不把它计进今天的完成数。',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textMuted, height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          '学校作业在「作业」页，做错的题在「复习」页，班级在「我的」页。',
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _sectionLabel(String title, String trailing) {
    return Row(
      children: [
        Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const Spacer(),
        Text(trailing,
            style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
      ],
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textMuted,
                            height: 1.35)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right,
                  size: 20, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「学习计划」入口页：`PlanTab` 本身是 `ListView`（没有 Scaffold），
/// 从提升页进独立页面时补一层壳。内容一行不删，仍是原来那个 tab 组件。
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
