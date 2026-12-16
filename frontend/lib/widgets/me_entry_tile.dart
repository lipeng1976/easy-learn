import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../design/tokens.dart';

/// 「我的」tab 的入口行。
///
/// 学生端、家长端、老师端共用一份（2026-12-16 老师端补上「我的」tab）：
/// 同一语义（一行可点的入口）只许有一个 widget，否则各画一套，间距 / 字阶早晚漂。
/// 这里只是展示与点击转发，**不含任何路由真值** —— 去哪里由调用方决定。
class MeEntryTile extends StatelessWidget {
  const MeEntryTile({
    super.key,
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
          style: const TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle,
          style: const TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted)),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: onTap,
    );
  }
}
