import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../constants/app_colors.dart';
import '../controllers/read_aloud_controller.dart';
import '../models/read_aloud_model.dart';
import '../design/tokens.dart';

/// 家长计划页上的朗读打卡方块。
///
/// ## 为什么是方块而不是一条 ListTile
///
/// 家长在这一页要看的是「今天读没读、读了多少」，一眼扫过去就该有答案；
/// 而「全部记录」是一个偶尔才点开的次级动作。方块承担前者的信息，
/// 右上角的小字链接承担后者 —— 两者混成一行会让「今天有没有打卡」这个
/// 最常看的信息变得不明显。
///
/// ## 数据按当前选中的孩子拉
///
/// 家长可能有多个孩子。不传 id 的话服务端会回「所有可见孩子」，
/// 方块上的次数就变成两个孩子的和，而名字只写了一个。
class ParentReadAloudCard extends StatefulWidget {
  const ParentReadAloudCard({
    super.key,
    required this.studentId,
    this.autoLoad = true,
  });

  /// 当前选中的孩子；空 = 还没绑定孩子，方块显示等待态。
  final String studentId;

  /// 是否在挂载/换孩子时自己去拉数据。
  ///
  /// 生产恒为 true。widget 测试把它关掉、直接往 controller 里塞记录 ——
  /// 测试环境没有 sqflite 的真实 IO，`loadFor` 的 await 永远不会回来，
  /// 整条用例会挂到超时，而它本来只想验一眼文案。
  final bool autoLoad;

  @override
  State<ParentReadAloudCard> createState() => _ParentReadAloudCardState();
}

class _ParentReadAloudCardState extends State<ParentReadAloudCard> {
  late final ReadAloudController c;

  @override
  void initState() {
    super.initState();
    c = Get.isRegistered<ReadAloudController>()
        ? Get.find<ReadAloudController>()
        : Get.put(ReadAloudController());
    _reload();
  }

  @override
  void didUpdateWidget(covariant ParentReadAloudCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 家长在顶栏换了孩子：方块必须跟着换，否则显示的是上一个孩子的成绩。
    if (oldWidget.studentId != widget.studentId) _reload();
  }

  void _reload() {
    if (!widget.autoLoad) return;
    if (widget.studentId.isEmpty) return;
    c.loadFor(widget.studentId);
  }

  void _openHistory() {
    Get.toNamed(
      '/read-aloud-logs',
      parameters: {'studentId': widget.studentId},
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final today = DateTime.now();
      final todays = c.logs
          .where((l) =>
              l.studentId == widget.studentId && _isToday(l.submittedAt, today))
          .toList();
      final seconds = todays.fold<int>(0, (sum, l) => sum + l.durationSec);
      final points = todays.fold<int>(0, (sum, l) => sum + l.points);

      return Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: InkWell(
          onTap: widget.studentId.isEmpty ? null : _openHistory,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              // 绿色边框：与下面紫色边框的听写卡区分（见 `AppColors.readAloud`）。
              border: Border.all(color: AppColors.readAloud, width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      todays.isEmpty
                          ? Icons.record_voice_over_outlined
                          : Icons.record_voice_over,
                      size: 18,
                      color: todays.isEmpty
                          ? AppColors.textMuted
                          : AppColors.success,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      '朗读打卡',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    // 右上角：所有记录。做成小按钮而不是整块可点，
                    // 因为方块主体还要留给「今天怎么样」。
                    TextButton(
                      onPressed:
                          widget.studentId.isEmpty ? null : _openHistory,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('所有记录 ›'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  widget.studentId.isEmpty
                      ? '还没有绑定孩子'
                      : todays.isEmpty
                          ? '今天还没有朗读'
                          : '今天已朗读 ${todays.length} 次 · '
                              '${_duration(seconds)}'
                              '${points > 0 ? ' · +$points 分' : ''}',
                  style: TextStyle(
                    fontSize: todays.isEmpty ? 13 : 15,
                    fontWeight:
                        todays.isEmpty ? FontWeight.w400 : FontWeight.w700,
                    color: todays.isEmpty
                        ? AppColors.textMuted
                        : AppColors.text,
                  ),
                ),
                if (todays.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    _summaryLine(todays),
                    style: const TextStyle(
                      fontSize: AppType.labelSize,
                      color: AppColors.textMuted,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }

  /// 今天读了哪几篇 + 各自时长，最多两条。
  static String _summaryLine(List<ReadAloudLog> logs) {
    final parts = logs
        .take(2)
        .map((l) => '${l.subject}·${l.materialTitle} ${l.durationLabel}')
        .join('，');
    return logs.length > 2 ? '$parts …' : parts;
  }

  static bool _isToday(String raw, DateTime today) {
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return false;
    final local = parsed.toLocal();
    return local.year == today.year &&
        local.month == today.month &&
        local.day == today.day;
  }

  static String _duration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return m > 0 ? '$m 分 ${s.toString().padLeft(2, '0')} 秒' : '$s 秒';
  }
}
