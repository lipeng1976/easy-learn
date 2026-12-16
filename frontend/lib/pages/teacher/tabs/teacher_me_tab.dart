import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/subject_colors.dart';
import '../../../controllers/auth_controller.dart';
import '../../../design/tokens.dart';
import '../../../widgets/me_entry_tile.dart';

/// 老师端「我的」tab（2026-12-16 新增）。
///
/// 老师端此前没有这一页：12-15 撤顶栏时，「使用帮助 / 个人信息」两个
/// IconButton 被临时挂在常驻班级条 `TeacherContextBar` 上（那时老师没有
/// 「我的」tab，入口不能跟着顶栏一起消失）。现在与家长端、学生端对齐 ——
/// 底栏第五个一级入口就是「我的」，那两个入口迁进来，班级条只剩纯班级上下文。
///
/// 🔴 判据（`teacher_navigation_map_test.dart` / `teacher_chrome_test.dart`）
/// 盯的就是这件事：迁走之后班级条上那两个 tooltip 必须消失，
/// 而「我的」页里两条路由落点一个不少 —— 只加一页、入口丢了也是静默失败。
///
/// 身份卡写「任教学科」而不是「年级」：老师没有年级，账号上真正属于他的
/// 是 `UserModel.subject`（迁移 037，服务端按它剪作业范围）。没填时如实说
/// 「未设置」，不拿占位词冒充。
class TeacherMeTab extends StatelessWidget {
  const TeacherMeTab({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Get.isRegistered<AuthController>()
        ? Get.find<AuthController>()
        : null;

    // 🔴 没登录（测试里也没注册 AuthController）时**不能**包 Obx：builder 里
    // 一个响应式变量都没有，GetX 会判「improper use of Obx」抛异常，把整页
    // build 打断 —— 表现是两个入口全都不见（静默失败，不是身份卡本身坏）。
    // 与家长端 `ParentMeTab` 同一个坑，写法照抄。
    final identityCard = auth == null
        ? _identityCard('老师', '')
        : Obx(() {
            final user = auth.currentUser.value;
            return _identityCard(user?.name ?? '老师', user?.subject ?? '');
          });

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        identityCard,
        const SizedBox(height: 18),
        _sectionLabel('常用', '原来在顶部班级条上'),
        const SizedBox(height: 10),
        const _TeacherMeEntry(
          icon: Icons.person_outline,
          title: '个人信息',
          subtitle: '姓名、性别、任教学科与兴趣爱好',
          onTapTo: '/profile',
        ),
        const _TeacherMeEntry(
          icon: Icons.help_outline,
          title: '使用帮助',
          subtitle: '功能说明与常见问题',
          onTapTo: '/help',
        ),
      ],
    );
  }

  /// 身份卡：名字 + 任教学科。[subject] 空串时写「未设置」而不是留白 ——
  /// 老师看不到自己任教学科的话，会以为作业范围是系统随机给的。
  Widget _identityCard(String name, String subject) {
    final subjectLabel = subject.isEmpty ? '任教学科未设置' : '任教学科 $subject';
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
              name.isEmpty ? '师' : name.substring(0, 1),
              style: const TextStyle(
                fontSize: AppType.titleSize,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: AppType.titleSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    // 学科色只有一份真值（`kSubjectColors`）；未知科目给中性灰。
                    if (subject.isNotEmpty) ...[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: subjectColor(subject),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      subjectLabel,
                      style: const TextStyle(
                        fontSize: AppType.labelSize,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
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
        Text(
          title,
          style: const TextStyle(
            fontSize: AppType.bodySize,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Spacer(),
        Text(
          trailing,
          style: const TextStyle(
            fontSize: AppType.captionSize,
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

/// 老师端「我的」tab 的入口行。
///
/// 与学生端 [MeEntryTile] 的关系和家长端一致：外观由公共组件给出，
/// 这里只是把静态路由字符串转成回调 —— 用字符串常量能让「两项落点」
/// 被源码判据逐条钉住，不必搭登录态去点。
class _TeacherMeEntry extends StatelessWidget {
  const _TeacherMeEntry({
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