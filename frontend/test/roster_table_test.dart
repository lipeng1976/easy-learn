import 'package:easy_learn_app/models/classroom_model.dart';
import 'package:easy_learn_app/widgets/roster_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 共享花名册表格判据（2026-12-04）：
/// 老师端与学生端必须看到**同一块**表格——紧凑、学号在名前、按性别底色。
/// 这里直接 pump [RosterTable]，盯住渲染本身；老师端点击改学号另在
/// teacher_page_layout_test.dart 覆盖，学生端只读靠 [onCellTap] 缺省保证。

Widget _pumpTable(List<ClassroomMemberModel> members) =>
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360, // 常规手机 ⇒ 3 列
          child: RosterTable(members: members),
        ),
      ),
    );

List<ClassroomMemberModel> _members() => [
      ClassroomMemberModel(studentId: 's1', name: '林小宇', studentNo: '01', gender: '男'),
      ClassroomMemberModel(studentId: 's2', name: '欧阳娜娜', studentNo: '', gender: '女'),
      ClassroomMemberModel(studentId: 's3', name: '王小明', studentNo: '03', gender: ''),
    ];

void main() {
  testWidgets('共享表格：学号在姓名前、按性别上底色（学生端与老师端同一块）', (tester) async {
    await tester.pumpWidget(_pumpTable(_members()));
    expect(tester.takeException(), isNull);
    expect(find.text('01 林小宇'), findsOneWidget);
    expect(find.text('— 欧阳娜娜'), findsOneWidget);
    expect(find.text('03 王小明'), findsOneWidget);
    // 旧 ListTile/头像列表不再出现。
    expect(find.byType(ListTile), findsNothing);
    expect(find.byType(CircleAvatar), findsNothing);

    void expectCellBg(String label, Color color) {
      expect(
        find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.color == color,
          ),
        ),
        findsOneWidget,
      );
    }

    // 2026-12-16 改色：男浅蓝、女浅红（旧值 0xFFE3F4E8 / 0xFFFCE4EC）。
    expectCellBg('01 林小宇', const Color(0xFFE3EFFB));
    expectCellBg('— 欧阳娜娜', const Color(0xFFFBE7E7));
    expectCellBg('03 王小明', const Color(0xFFECEEF4));
  });

  testWidgets('共享表格：只读时不点、学号竖排按列切分', (tester) async {
    final cols = rosterColumns(sortRosterByStudentNo(_members()), count: 2);
    expect(cols.length, 2);
    expect(cols[0].map((m) => m.name), ['林小宇', '王小明']);
    expect(cols[1].map((m) => m.name), ['欧阳娜娜']);

    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360,
          child: RosterTable(members: _members(), onCellTap: (_) => taps++),
        ),
      ),
    ));
    await tester.tap(find.text('01 林小宇'));
    await tester.pumpAndSettle();
    expect(taps, 1, reason: '传了 onCellTap 才可点（老师改学号）');
  });
}
