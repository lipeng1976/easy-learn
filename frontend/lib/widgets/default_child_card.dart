import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../controllers/parent_controller.dart';

/// 「默认孩子」设置卡：多孩家长在个人信息页指定进来先看谁。
///
/// ## 为什么入口在个人信息页，不在顶栏下拉旁
///
/// 顶栏的宽度预算是钉死的（`parent_app_bar_test.dart` 按真机宽度断言
/// 名字不被省略），再加一个按钮就会把孩子名字挤没。而「设默认」本来就是
/// 低频的设置动作，和「改密码」「朗读偏好」放一起才符合直觉：
/// 顶栏下拉只负责「这次看谁」，这里负责「每次打开先看谁」。
///
/// ## 只有多孩才出现
///
/// 一个孩子时「默认」没有意义 —— 显示一张只能选一个人的卡反而让人困惑。
class DefaultChildCard extends StatelessWidget {
  final List<ParentChild> students;
  final String defaultId;
  final Future<void> Function(String childId) onSetDefault;

  const DefaultChildCard({
    super.key,
    required this.students,
    required this.defaultId,
    required this.onSetDefault,
  });

  @override
  Widget build(BuildContext context) {
    if (students.length < 2) return const SizedBox.shrink();

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '默认孩子',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            const SizedBox(height: 6),
            const Text(
              '每次打开 App 先看这个孩子。在首页顶栏切换只看本次，不会改这里。',
              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: students.map((child) {
                final isDefault = child.id == defaultId;
                return ChoiceChip(
                  label: Text(child.name),
                  selected: isDefault,
                  showCheckmark: false,
                  avatar: isDefault
                      ? const Icon(Icons.star_rounded, size: 14, color: Colors.white)
                      : null,
                  selectedColor: AppColors.primary,
                  labelStyle: TextStyle(
                    color: isDefault ? Colors.white : AppColors.text,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                  onSelected: isDefault
                      ? null
                      : (_) => onSetDefault(child.id),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}
