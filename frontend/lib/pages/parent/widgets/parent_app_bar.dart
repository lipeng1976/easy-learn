import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../controllers/parent_controller.dart';
import '../../shared/daily_comment_page.dart';
import 'parent_context_bar.dart';

/// 家长端顶栏（两行）。
///
/// 第一行只剩**通知 + 个人信息**：原来的孩子下拉与每日点评都挪到第二行的
/// [ParentContextBar]（48dp 常驻上下文条）；头像下拉里的五项在第五个一级
/// tab「我的」里（[ParentMeTab] 的落地页）。原因见那里 ——
/// 切孩子是全局真值，不该只在点开菜单时才看得见。
///
/// ## 为什么仍然把两行做在同一个 PreferredSizeWidget 里
///
/// 这里原来藏着一个**只在真机上才看得见**的 bug：孩子多于 1 个时，
/// 标题换成「孩子下拉选择器」，紧挨着它就会出现黄黑斜纹的
/// 「OVERFLOWED BY 51 PIXELS」（AppBar 的按钮吃掉宽度 + 下拉不收缩）。
/// 两行放进同一个组件后，宽度预算才是一个能被测试钉住的东西：
/// `test/parent_app_bar_test.dart` 按真机宽度渲染，断言既不溢出、
/// 名字也没被省略（只断前者的话，把名字藏起来也能通过）。
///
/// 参数全是普通值，不是控制器：测试给几个字面量就能渲染。
class ParentAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ParentAppBar({
    super.key,
    required this.students,
    required this.selectedId,
    required this.onSelect,
    required this.unreadCount,
    this.title = '家长端',
    this.lastUpdatedAt,
    this.onDailyComment,
  });

  /// 已结伴的孩子。常驻条上多于一个才出现切换下拉。
  final List<ParentChild> students;
  final String selectedId;
  final ValueChanged<String> onSelect;

  /// 未读消息数，用于铃铛上的红点。
  final int unreadCount;

  /// 顶栏标题由当前 tab 的单一真值给出（`ParentTab.title`）。
  /// 默认值只在单独渲染组件的测试里用。
  final String title;

  /// 这份数据快照的刷新时刻，`null` = 尚未成功刷新过。
  final DateTime? lastUpdatedAt;

  /// 每日点评入口。挪到常驻条上，但功能一个不少。
  final VoidCallback? onDailyComment;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 48);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      title: Text(title),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(48),
        child: ParentContextBar(
          students: students,
          selectedId: selectedId,
          onSelect: onSelect,
          lastUpdatedAt: lastUpdatedAt,
          onDailyComment: onDailyComment ?? () => Get.to(() => const DailyCommentPage()),
        ),
      ),
      actions: [
        Stack(
          alignment: Alignment.topRight,
          children: [
            IconButton(
              onPressed: () => Get.toNamed('/notifications'),
              icon: const Icon(Icons.notifications_active_outlined),
              tooltip: '消息通知',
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
        // 头像下拉整个撤掉：伴学消息 / 伴学绑定 / 个人信息 / ima 设置 /
        // 使用帮助五项全部落到第五个一级 tab「我的」（ParentMeTab），
        // 顶栏只留通知与个人信息两个随时要用的图标 —— 和学生端一致。
        // ima 设置不再单列：它是「我的 > 设置」里 ima 同步卡的下一级。
        IconButton(
          onPressed: () => Get.toNamed('/profile'),
          icon: const Icon(Icons.person_outline),
          tooltip: '个人信息',
        ),
      ],
    );
  }
}
