import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../controllers/parent_controller.dart';
import '../../shared/daily_comment_page.dart';
import 'parent_context_bar.dart';

/// 家长端顶栏（**单行 48dp**）。
///
/// 2026-12-15：原来是两行 —— 第一行是「tab 标题 + 通知 + 个人信息」，
/// 第二行是 [ParentContextBar] 常驻上下文条。真机反馈最上一层只有
/// 「伴学消息」和「个人信息」两个图标，个人信息已经在第五个一级 tab
/// 「我的」（[ParentMeTab]）里有入口，于是做了两件事：
///
/// 1. 个人信息图标撤掉，顶栏不再重复；
/// 2. 通知（伴学消息）下移进 [ParentContextBar]，与切孩子下拉并排。
///
/// 两行随之压成一行：整个标题行撤掉，顶栏就是上下文条本身 —— 当前 tab
/// 由底部导航的高亮表达，不再单独占 56dp 的标题行，正文多出一行空间。
///
/// ## 为什么仍然包在 AppBar 里
///
/// 不是要标题，而是要它处理状态栏内缩与 Material 背景。`toolbarHeight: 0`
/// 把标题行压成 0，剩下的 48dp 全部交给 [ParentContextBar]。
///
/// ## 宽度预算仍被钉住
///
/// 孩子多于 1 个时下拉 + 通知 + 每日点评 + 更新时间都挤在这一行，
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
    this.lastUpdatedAt,
    this.onDailyComment,
    this.onNotifications,
  });

  /// 已结伴的孩子。常驻条上多于一个才出现切换下拉。
  final List<ParentChild> students;
  final String selectedId;
  final ValueChanged<String> onSelect;

  /// 未读消息数，用于铃铛上的红点。
  final int unreadCount;

  /// 这份数据快照的刷新时刻，`null` = 尚未成功刷新过。
  final DateTime? lastUpdatedAt;

  /// 每日点评入口。挪到常驻条上，但功能一个不少。
  final VoidCallback? onDailyComment;

  /// 通知入口（伴学消息）。默认跳通知页；测试可注入回调。
  final VoidCallback? onNotifications;

  static const double _barHeight = 48;

  @override
  Size get preferredSize => const Size.fromHeight(_barHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      // 标题行整个撤掉：当前 tab 由底部导航高亮表达。保留 AppBar 是为了
      // 状态栏内缩与 Material 背景，`toolbarHeight: 0` 让它不占高度。
      toolbarHeight: 0,
      automaticallyImplyLeading: false,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(_barHeight),
        child: ParentContextBar(
          students: students,
          selectedId: selectedId,
          onSelect: onSelect,
          lastUpdatedAt: lastUpdatedAt,
          onDailyComment: onDailyComment ?? () => Get.to(() => const DailyCommentPage()),
          unreadCount: unreadCount,
          onNotifications: onNotifications ?? () => Get.toNamed('/notifications'),
        ),
      ),
    );
  }
}
