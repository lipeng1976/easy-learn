import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../controllers/auth_controller.dart';
import '../../../controllers/notification_controller.dart';
import '../../../widgets/me_entry_tile.dart';
import '../classroom_tab.dart';
import '../../../design/tokens.dart';

/// 学生端「我的」tab（2026-12-14 新增）。
///
/// 两件事：① 顶栏 5→2 之后，把「伴学结伴 / 个人信息 / 使用帮助 / 伴学消息」
/// 四个图标收成入口行；② 低频的「班级（学校）」从一级 tab 降到这里的一个入口，
/// 点进去仍是完整的 `ClassroomTab`，一件事没删。
///
/// 🔴 可选能力不在这里铺开：ima 同步与版本更新都收在「设置」(`/settings`) 里，
/// 那边已经处理了「没有 ima 的人」这一支，不复制第二份，避免没开通的孩子点进来看到红条。
class MeTab extends StatelessWidget {
  const MeTab({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Get.isRegistered<AuthController>()
        ? Get.find<AuthController>()
        : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Obx(() {
          final user = auth?.currentUser.value;
          final name = user?.name ?? '同学';
          final grade = user?.grade ?? '';
          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.12),
                  child: Text(
                    name.isEmpty ? '学' : name.substring(0, 1),
                    style: const TextStyle(
                        fontSize: AppType.titleSize,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryText),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          style: const TextStyle(
                              fontSize: AppType.titleSize, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text(
                        grade.isEmpty ? '学生' : grade,
                        style: const TextStyle(
                            fontSize: AppType.labelSize, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 18),
        _sectionLabel('常用', '原来在右上角'),
        const SizedBox(height: 10),
        // 2026-12-15 顶栏整个撤掉：通知铃铛不再常驻顶部，入口收进这里；
        // 未读份数写在副标题上，底栏「我的」图标另有红点提示。
        const StudentNotificationsEntry(),
        MeEntryTile(
          icon: Icons.pets_rounded,
          title: '萌宠',
          subtitle: '领养、喂养、积分兑鱼干',
          onTap: () => Get.toNamed('/pet-center'),
        ),
        MeEntryTile(
          icon: Icons.person_outline,
          title: '个人信息',
          subtitle: '资料、年级学期与兴趣爱好',
          onTap: () => Get.toNamed('/profile'),
        ),
        MeEntryTile(
          icon: Icons.settings_outlined,
          title: '设置',
          subtitle: '朗读设置 · ima 知识库同步 · 版本更新 · 测试版本验证',
          onTap: () => Get.toNamed('/settings'),
        ),
        MeEntryTile(
          icon: Icons.group_add_outlined,
          title: '伴学结伴',
          subtitle: '申请加入班级、结伴关系',
          onTap: () => Get.toNamed('/binding'),
        ),
        MeEntryTile(
          icon: Icons.chat_bubble_outline,
          title: '伴学消息',
          subtitle: '和家长 / 同学的聊天',
          onTap: () => Get.toNamed('/chat'),
        ),
        MeEntryTile(
          icon: Icons.help_outline,
          title: '使用帮助',
          subtitle: '功能说明与常见问题',
          onTap: () => Get.toNamed('/help'),
        ),
        const SizedBox(height: 18),
        _sectionLabel('学校 / 班级', '低频，暂放这里'),
        const SizedBox(height: 6),
        const Text(
          '这块用得少，从底部导航移到这里；功能保持原样。',
          style: TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        MeEntryTile(
          icon: Icons.school_outlined,
          title: '班级',
          subtitle: '看公告与花名册 · 发布当天作业 · 接收同学发的作业',
          onTap: () => Get.toNamed('/classroom'),
        ),
      ],
    );
  }

  Widget _sectionLabel(String title, String trailing) {
    return Row(
      children: [
        Text(title,
            style: const TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w700)),
        const Spacer(),
        Text(trailing,
            style: const TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted)),
      ],
    );
  }
}

/// 「消息通知」入口行（原来只挂在顶栏铃铛上）。
///
/// 控制器用 `Get.isRegistered` 守着：某些单测只 pump `MeTab` 而不注册通知控制器，
/// 没注册时仍给出入口（只是没有未读数）—— 入口不能因为环境不同而消失。
class StudentNotificationsEntry extends StatelessWidget {
  const StudentNotificationsEntry({super.key});

  @override
  Widget build(BuildContext context) {
    Widget tile(String subtitle) => MeEntryTile(
          icon: Icons.notifications_none,
          title: '消息通知',
          subtitle: subtitle,
          onTap: () => Get.toNamed('/notifications'),
        );
    if (!Get.isRegistered<NotificationController>()) {
      return tile('作业、复习与家长提醒');
    }
    final controller = Get.find<NotificationController>();
    return Obx(() {
      final unread = controller.unreadCount;
      return tile(unread > 0 ? '$unread 条未读' : '作业、复习与家长提醒');
    });
  }
}

/// 「班级」入口页：`ClassroomTab` 的根是 `Obx(RefreshIndicator ...)`，
/// 从「我的」页进独立页面时补一层 Scaffold。三件事（公告 / 发布 / 接收）一行不删。
class ClassroomEntryPage extends StatelessWidget {
  const ClassroomEntryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('班级')),
      body: const ClassroomTab(),
    );
  }
}
