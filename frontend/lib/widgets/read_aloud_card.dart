import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../constants/app_colors.dart';
import '../controllers/read_aloud_controller.dart';
import '../design/tokens.dart';

/// 计划页的朗读打卡入口卡。
///
/// 显示今天有没有打过卡、累计多少条；点进去才是录音页 ——
/// 「今天要做什么」和「怎么录」是两个问题，塞一张卡里会把它撑爆。
///
/// 边框固定绿色（`AppColors.readAloud`），与下面紫色的听写卡区分；
/// 标题加粗，扫一眼就知道是哪一块。
class ReadAloudCard extends StatefulWidget {
  const ReadAloudCard({super.key});

  @override
  State<ReadAloudCard> createState() => _ReadAloudCardState();
}

class _ReadAloudCardState extends State<ReadAloudCard> {
  late final ReadAloudController c;

  @override
  void initState() {
    super.initState();
    c = Get.isRegistered<ReadAloudController>()
        ? Get.find<ReadAloudController>()
        : Get.put(ReadAloudController());
    c.load();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final today = DateTime.now();
      final key = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
      final doneToday = c.logs.any((l) => l.submittedAt.startsWith(key));
      return Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: InkWell(
          onTap: () => Get.toNamed('/read-aloud'),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.readAloud, width: 1.5),
            ),
            child: ListTile(
              leading: Icon(Icons.record_voice_over,
                  color: doneToday ? AppColors.readAloud : AppColors.primary),
              title: const Text(
                '朗读打卡 · 英语 / 语文',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(doneToday
                  ? '今天已朗读 · 累计 ${c.logs.length} 次'
                  : '选素材或自己拿书读，录音计时得积分'),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
        ),
      );
    });
  }
}
