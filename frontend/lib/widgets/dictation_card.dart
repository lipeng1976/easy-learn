import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../constants/app_colors.dart';
import '../design/tokens.dart';

/// 计划页的听写入口卡。家长端与学生端共用 —— 同一个功能、同一个页面，
/// 权限由 RLS 决定，不需要两套 UI 两套代码。
///
/// 与朗读打卡卡是**同一类小事、两条不同流程**：朗读是「读一段并录音」，
/// 听写是「听词写词」。两块上下挨着出现，所以各自固定一个边框色
/// （听写=紫，朗读=绿，见 `AppColors.dictation` / `AppColors.readAloud`），
/// 标题加粗 —— 一眼分清是哪一块，不用逐字读标题。
class DictationCard extends StatelessWidget {
  const DictationCard({super.key});

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: InkWell(
          onTap: () => Get.toNamed('/dictation'),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.dictation, width: 1.5),
            ),
            child: const ListTile(
              leading: Icon(Icons.hearing, color: AppColors.dictation),
              title: Text(
                '听写 · 语文 / 英语',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text('选课文或单元，按间隔逐词报，完成后出清单'),
              trailing: Icon(Icons.chevron_right),
            ),
          ),
        ),
      );
}
