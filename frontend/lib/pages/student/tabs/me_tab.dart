import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../controllers/auth_controller.dart';
import '../classroom_tab.dart';

/// 学生端「我的」tab（2026-12-14 新增）。
///
/// 两件事：① 顶栏 5→2 之后，把「伴学结伴 / 个人信息 / 使用帮助 / 伴学消息」
/// 四个图标收成入口行；② 低频的「班级（学校）」从一级 tab 降到这里的一个入口，
/// 点进去仍是完整的 `ClassroomTab`，一件事没删。
///
/// 🔴 可选能力不在这里铺开：ima 设置的入口仍在 `/profile`（那边已经处理了
/// 「没有 ima 的人」这一支），不复制第二份，避免没开通的孩子点进来看到红条。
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
              borderRadius: BorderRadius.circular(16),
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
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text(
                        grade.isEmpty ? '学生' : grade,
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textMuted),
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
        _EntryTile(
          icon: Icons.person_outline,
          title: '个人信息',
          subtitle: '资料、年级学期与安全设置',
          onTap: () => Get.toNamed('/profile'),
        ),
        _EntryTile(
          icon: Icons.settings_outlined,
          title: '设置',
          subtitle: '朗读设置 · ima 知识库同步 · 版本更新 · 测试版本验证',
          onTap: () => Get.toNamed('/settings'),
        ),
        _EntryTile(
          icon: Icons.group_add_outlined,
          title: '伴学结伴',
          subtitle: '申请加入班级、结伴关系',
          onTap: () => Get.toNamed('/binding'),
        ),
        _EntryTile(
          icon: Icons.chat_bubble_outline,
          title: '伴学消息',
          subtitle: '和家长 / 同学的聊天',
          onTap: () => Get.toNamed('/chat'),
        ),
        _EntryTile(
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
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        _EntryTile(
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
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const Spacer(),
        Text(trailing,
            style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
      ],
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      minTileHeight: 48,
      leading: Icon(icon, color: AppColors.primary, size: 22),
      title: Text(title,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: onTap,
    );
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
