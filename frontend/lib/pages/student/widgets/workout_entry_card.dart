import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../design/tokens.dart';

/// 「提升」页里的运动入口卡（2026-12-14）。
///
/// 提升 tab 直接铺开原计划页的内容，运动作为唯一一个额外入口放在页顶 ——
/// 这里只给一条路（`/boost-workout`），不复制运动页的任何规则或卡片。
/// 计划页本身不带这张卡（`/boost-plan` 路由仍是纯计划页）。
class WorkoutEntryCard extends StatelessWidget {
  const WorkoutEntryCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => Get.toNamed('/boost-workout'),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppColors.biology.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: const Icon(Icons.directions_run,
                    color: AppColors.biology, size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('运动计划',
                        style: TextStyle(
                            fontSize: AppType.bodySize, fontWeight: FontWeight.w700)),
                    SizedBox(height: 3),
                    Text('每天的运动安排与完成打卡',
                        style: TextStyle(
                            fontSize: AppType.captionSize,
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
