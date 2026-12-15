import 'package:flutter/material.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/grades.dart';
import '../../../controllers/parent_controller.dart';
import 'child_selector.dart';
import '../../../design/tokens.dart';

/// 家长端**常驻孩子上下文条**：现在是首页顶栏的**唯一一行**（48dp）。
///
/// 为什么单独做一条而不是继续塞进 AppBar 标题：
/// `selectedStudentId` 是家长端的全局真值（切它会清 6 个控制器、点评草稿、
/// 进度卡 ever 重拉），原来却藏在一个下拉里，家长要「看着谁的数据」这件事
/// 得先点开菜单才知道。现在固定成一行：`头像 + 姓名 + 年级学期 + 切孩子`，
/// 右侧是这份快照的`更新于 HH:mm`。
///
/// 2026-12-15：原来上面还有一行「tab 标题 + 通知 + 个人信息」。按真机反馈
/// 把两行压成一行：标题行整个撤掉（当前 tab 由底栏高亮表达），
/// 「伴学消息」通知挪到这一行与切孩子下拉并排，个人信息图标撤掉
/// （入口在第五个 tab「我的」里，顶栏不再重复）。
///
/// 🔴 时间只读控制器里 `loadData()` **真正跑完**时记下的值；
/// 没刷新过就写「尚未更新」，绝不现场 `DateTime.now()` 装新 ——
/// 那会让一份旧快照看起来是刚取的。
///
/// 年级学期同样只展示档案里的真值：空 / `未填写` 就写「年级未填」，
/// 不猜一个年级。教材与该年级的**具体比对**仍留在教材页
/// （`GradeTermMismatchNotice`），这里不凭空造一个全局「不匹配」结论。
class ParentContextBar extends StatelessWidget {
  const ParentContextBar({
    super.key,
    required this.students,
    required this.selectedId,
    required this.onSelect,
    required this.lastUpdatedAt,
    required this.onDailyComment,
    required this.unreadCount,
    required this.onNotifications,
  });

  final List<ParentChild> students;
  final String selectedId;
  final ValueChanged<String> onSelect;

  /// `null` = 还没有一次完整刷新。由 `ParentController.lastRefreshedAt` 传入。
  final DateTime? lastUpdatedAt;

  /// 每日点评从顶栏挪到这里，仍然是家长每天要做的一件事，不能丢。
  final VoidCallback onDailyComment;

  /// 未读消息数，用于铃铛上的红点。
  final int unreadCount;

  /// 点铃铛进通知页（原来在标题行右侧，2026-12-15 挪到这行与选孩子并排）。
  final VoidCallback onNotifications;

  @override
  Widget build(BuildContext context) {
    final selected = students.isEmpty
        ? null
        : students.firstWhere(
            (c) => c.id == selectedId,
            orElse: () => students.first,
          );
    final name = selected?.name ?? '未选择孩子';
    final gradeText = selected == null ||
            selected.grade.isEmpty ||
            selected.grade == kGradeUnset
        ? '年级未填'
        : gradeTermLabel(selected.grade, selected.term);

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          // 圆角方块而不是圆形头像：`parent_app_bar_test.dart` 用「圆形
          // DecoratedBox」数未读红点，圆形头像会让那条判据数到两个而假红。
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              name.isEmpty ? '?' : name.substring(0, 1),
              style: const TextStyle(
                color: AppColors.primaryText,
                fontSize: AppType.labelSize,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  // 下拉的当前项也会渲染同一个名字；判据必须能只认常驻条这一份。
                  key: const ValueKey('parent-context-name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: AppType.bodySize,
                    fontWeight: FontWeight.w800,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  gradeText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: AppType.captionSize,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          // 只有一个孩子时没有可切的对象，就不摆一个点了没反应的下拉。
          if (students.length > 1)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 104),
              child: ChildSelectorDropdown(
                students: students,
                selectedId: selectedId,
                onSelect: onSelect,
              ),
            ),
          IconButton(
            onPressed: onDailyComment,
            icon: const Icon(Icons.edit_note_outlined, size: 19),
            tooltip: '每日点评',
            constraints: const BoxConstraints.tightFor(width: 40, height: 44),
            padding: EdgeInsets.zero,
          ),
          // 通知（伴学消息）：2026-12-15 从标题行右侧挪下来，与选孩子并排。
          // 红点仍用圆形 DecoratedBox —— `parent_app_bar_test` 靠它认未读。
          Stack(
            alignment: Alignment.topRight,
            children: [
              IconButton(
                onPressed: onNotifications,
                icon: const Icon(Icons.notifications_active_outlined, size: 19),
                tooltip: '消息通知',
                constraints: const BoxConstraints.tightFor(width: 40, height: 44),
                padding: EdgeInsets.zero,
              ),
              if (unreadCount > 0)
                const Positioned(
                  right: 8,
                  top: 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.danger,
                      shape: BoxShape.circle,
                    ),
                    child: SizedBox(width: 10, height: 10),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 2),
          Text(
            lastUpdatedAt == null ? '尚未更新' : '更新于 ${_hhmm(lastUpdatedAt!)}',
            style: const TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  static String _hhmm(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';
}
