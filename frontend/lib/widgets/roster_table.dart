import 'package:flutter/material.dart';

import '../models/classroom_model.dart';
import '../constants/app_colors.dart';
import '../design/tokens.dart';

/// 班级花名册表格：老师端和学生端共用同一块渲染。
///
/// 口径（2026-12-04）：接近 50 人时用紧凑表格，一行 2-3 人、按学号竖排，
/// 「学号 姓名」同行；未填中性灰。
///
/// 底色 2026-12-16 改过：男生浅蓝底、女生浅红底（原浅绿 / 浅粉）。
/// 色值只在 `design/tokens.dart` 的 `AppPalette` 定义一次，两端同时生效。
/// 只读是默认行为；老师端可传 [onCellTap] 打开改学号弹窗。
///
/// 排序/分列/底色都只在这一个文件定义，两端引用，避免两份逻辑漂。
/// 内部 id 永远不显示给用户看。

/// 学号升序：数字学号按数值比（2 排在 10 前，不是字典序），
/// 非数字退回字典序；没填学号的排最后，再按姓名兜底保证稳定。
List<ClassroomMemberModel> sortRosterByStudentNo(
  List<ClassroomMemberModel> members,
) {
  final sorted = List<ClassroomMemberModel>.from(members);
  sorted.sort((a, b) {
    final an = a.studentNo.trim();
    final bn = b.studentNo.trim();
    if (an.isEmpty != bn.isEmpty) return an.isEmpty ? 1 : -1;
    if (an.isNotEmpty) {
      final ai = int.tryParse(an);
      final bi = int.tryParse(bn);
      if (ai != null && bi != null && ai != bi) return ai.compareTo(bi);
      final cmp = an.compareTo(bn);
      if (cmp != 0) return cmp;
    }
    return a.name.compareTo(b.name);
  });
  return sorted;
}

/// 按列切分花名册：第一列按学号从上往下填满，再接着第二列。
List<List<ClassroomMemberModel>> rosterColumns(
  List<ClassroomMemberModel> sortedByNo, {
  required int count,
}) {
  if (sortedByNo.isEmpty || count < 1) {
    return const <List<ClassroomMemberModel>>[];
  }
  final cols = count > sortedByNo.length ? sortedByNo.length : count;
  final rows = (sortedByNo.length / cols).ceil();
  return [
    for (var c = 0; c < cols; c++)
      [
        for (var r = 0; r < rows; r++)
          if (c * rows + r < sortedByNo.length) sortedByNo[c * rows + r],
      ],
  ];
}

/// 花名册表格底色：男生浅蓝、女生浅红；未填写/其他走中性灰，绝不猜。
const _rosterBoyBg = AppColors.rosterBoyBg;
const _rosterGirlBg = AppColors.rosterGirlBg;
const _rosterUnknownBg = AppColors.rosterUnknownBg;

Color rosterCellBackground(String gender) {
  switch (gender.trim()) {
    case '男':
      return _rosterBoyBg;
    case '女':
      return _rosterGirlBg;
    default:
      return _rosterUnknownBg;
  }
}

/// 共享花名册表格。窄屏 2 列、常规手机 3 列；外部只决定点击行为。
class RosterTable extends StatelessWidget {
  const RosterTable({
    super.key,
    required this.members,
    this.onCellTap,
    this.busy = false,
  });

  final List<ClassroomMemberModel> members;
  /// 传了才可点（老师改学号）；学生端不传 ⇒ 纯只读。
  final void Function(ClassroomMemberModel)? onCellTap;
  /// 老师端 busy 时禁止点击改学号。
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 窄屏 2 列、常规手机 3 列：一行 2-3 个学生。
        final columnCount = constraints.maxWidth >= 330 ? 3 : 2;
        final cols = rosterColumns(
          sortRosterByStudentNo(members),
          count: columnCount,
        );
        final maxRows = cols.fold<int>(
          0,
          (m, col) => col.length > m ? col.length : m,
        );
        return Table(
          defaultColumnWidth: const FlexColumnWidth(),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            for (var r = 0; r < maxRows; r++)
              TableRow(
                children: [
                  for (var c = 0; c < columnCount; c++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 2,
                      ),
                      // 人少时 cols 可能不足 columnCount 列，空位留白不要越界。
                      child: c < cols.length && r < cols[c].length
                          ? _cell(cols[c][r])
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _cell(ClassroomMemberModel member) {
    final canTap = onCellTap != null && !busy;
    final bg = rosterCellBackground(member.gender);
    final label = member.studentNo.isEmpty
        ? '— ${member.name}'
        : '${member.studentNo} ${member.name}';
    return Container(
      color: bg,
      height: 30,
      alignment: Alignment.center,
      child: InkWell(
        onTap: canTap ? () => onCellTap!(member) : null,
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.darkInk,
              fontSize: AppType.labelSize,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
