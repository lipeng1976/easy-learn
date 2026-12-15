import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../controllers/auth_controller.dart';
import '../../../widgets/me_entry_tile.dart';
import '../../../design/tokens.dart';

/// 家长端「我的」tab（2026-12-14）。
///
/// 家长端此前没有这一页：头像菜单里挂着「伴学消息 / 伴学绑定 / 个人信息 /
/// ima 设置 / 使用帮助」五项，而顶栏第一行的头像下拉在窄屏上反复挤占宽度。
/// 现在和学生端对齐 —— 底部第五个一级入口就是「我的」，头像菜单整个撤掉，
/// 那五项一个不少地落在这里。
///
/// 🔴 ima 同步 / 版本更新 / 测试版本验证**不在这里单列**：它们和学生端一样
/// 收在「设置」(`/settings`) 里，那边处理了「没开通 ima」「不是 beta 通道」
/// 的降级，不在 5 个 tab 之间复制第二份状态。原来头像菜单里的「ima 设置」
/// 是这个设置页里 ImaSyncCard「管理」按钮的目的地，路还在，只是多了一层。
class ParentMeTab extends StatelessWidget {
  const ParentMeTab({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Get.isRegistered<AuthController>()
        ? Get.find<AuthController>()
        : null;

    // 🔴 没登录（测试里也没注册 AuthController）时**不能**包 Obx：builder 里
    // 一个响应式变量都没有，GetX 会判「improper use of Obx」抛异常，把整页
    // build 打断 —— 表现是五个入口全都不见（静默失败，不是身份卡本身坏）。
    // 有 auth 时才订阅 currentUser，真机上改名仍会即时刷新。
    final identityCard = auth == null
        ? _identityCard('家长')
        : Obx(() => _identityCard(auth.currentUser.value?.name ?? '家长'));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        identityCard,
        const SizedBox(height: 18),
        _sectionLabel('常用', '原来在右上角头像里'),
        const SizedBox(height: 10),
        const _ParentMeEntry(
          icon: Icons.person_outline,
          title: '个人信息',
          subtitle: '资料、年级学期与兴趣爱好',
          onTapTo: '/profile',
        ),
        const _ParentMeEntry(
          icon: Icons.settings_outlined,
          title: '设置',
          subtitle: '朗读设置 · ima 知识库同步 · 版本更新 · 测试版本验证',
          onTapTo: '/settings',
        ),
        const _ParentMeEntry(
          icon: Icons.group_outlined,
          title: '伴学绑定',
          subtitle: '结伴关系与孩子管理',
          onTapTo: '/binding',
        ),
        const _ParentMeEntry(
          icon: Icons.chat_bubble_outline,
          title: '伴学消息',
          subtitle: '和老师、孩子的聊天',
          onTapTo: '/chat',
        ),
        const _ParentMeEntry(
          icon: Icons.help_outline,
          title: '使用帮助',
          subtitle: '功能说明与常见问题',
          onTapTo: '/help',
        ),
      ],
    );
  }

  Widget _identityCard(String name) {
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
              name.isEmpty ? '家' : name.substring(0, 1),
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
                const Text('家长账号',
                    style: TextStyle(fontSize: AppType.labelSize, color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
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

/// 家长端「我的」tab 的入口行。
///
/// 不复用学生端的 [MeEntryTile] 回调签名：这里路由是**静态的**，
/// 用字符串常量就能让「五项落点」被源码判据逐条钉住，不必搭登录态去点。
/// 外观（高度 / 字阶 / 图标色）仍由公共组件给出。
class _ParentMeEntry extends StatelessWidget {
  const _ParentMeEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTapTo,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String onTapTo;

  @override
  Widget build(BuildContext context) {
    return MeEntryTile(
      icon: icon,
      title: title,
      subtitle: subtitle,
      onTap: () => Get.toNamed(onTapTo),
    );
  }
}
