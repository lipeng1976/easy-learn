import 'package:flutter/material.dart';

import '../../../constants/app_colors.dart';
import '../../../models/classroom_model.dart';
import '../../../design/tokens.dart';

/// 老师端的常驻班级上下文条。
///
/// 老师没有「可见学生」，家长那条「更新于 + 切孩子」对他不成立；
/// 他的上下文是**当前在看的班**：哪一班、我在这个班是班主任还是任课老师、
/// 班级号、多少人，以及就地切班。
///
/// 切班必须走外部传入的 `onSelect`（老师首页的 `_openSelected`）——
/// 它会把成员 / 老师 / 待确认 / 作业完成 / 公告一起重拉。这里只发意图，
/// 不自己装一份数据，也不现场 `DateTime.now()` 冒充「刚更新」。
///
/// 2026-12-15 顶栏撤掉后，原顶栏的「使用帮助 / 个人信息」曾落在这条上；
/// 2026-12-16 老师端补上底栏第五页「我的」后，那两个入口迁进该页，
/// 这条退回纯班级上下文（与学生端、家长端的骨架对齐）。
class TeacherContextBar extends StatelessWidget {
  const TeacherContextBar({
    super.key,
    required this.classrooms,
    required this.selectedId,
    this.onSelect,
  });

  final List<ClassroomModel> classrooms;
  final String? selectedId;
  final ValueChanged<String>? onSelect;

  static const double barHeight = 56;

  @override
  Widget build(BuildContext context) {
    ClassroomModel? selected;
    for (final room in classrooms) {
      if (room.id == selectedId) {
        selected = room;
        break;
      }
    }

    final name = selected?.name ?? '尚未选择班级';
    final role = selected == null
        ? '建班后在这里切换'
        : selected.isHead
            ? '班主任'
            : '任课老师';
    final meta = selected == null
        ? role
        : '$role · 班级号 ${selected.code} · ${selected.memberCount} 名学生';

    return Container(
      height: barHeight,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: AppColors.border, width: 1),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: AppColors.primary.withValues(alpha: 0.12),
            child: Text(
              name.isEmpty ? '?' : name.substring(0, 1),
              style: const TextStyle(
                color: AppColors.primaryText,
                fontSize: AppType.labelSize,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  key: const Key('teacher-context-name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: AppType.bodySize,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  meta,
                  key: const Key('teacher-context-meta'),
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
          // 2026-12-16：原来挂在这里的「使用帮助 / 个人信息」已迁进底栏第五页
          // 「我的」（TeacherMeTab）。这条只表达班级上下文，不再兼任功能入口。
          if (classrooms.isNotEmpty && onSelect != null)
            PopupMenuButton<String>(
              key: const Key('teacher-context-switch'),
              tooltip: '切换班级',
              onSelected: onSelect,
              itemBuilder: (context) => [
                for (final room in classrooms)
                  PopupMenuItem<String>(
                    value: room.id,
                    child: Text(
                      room.id == selectedId ? '✓ ${room.name}' : room.name,
                    ),
                  ),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '切换班级',
                      style: TextStyle(fontSize: AppType.labelSize, color: AppColors.primaryText),
                    ),
                    Icon(Icons.expand_more, size: 16, color: AppColors.primary),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
