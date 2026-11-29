import 'dart:io';

import 'package:easy_learn_app/controllers/read_aloud_controller.dart';
import 'package:easy_learn_app/models/read_aloud_model.dart';
import 'package:easy_learn_app/widgets/parent_read_aloud_card.dart';
import 'package:easy_learn_app/widgets/read_aloud_logs_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 家长端朗读方块的判据。
///
/// 压的是那次真实的「孩子打了卡、家长看不到」：入口原本放在积分页，
/// 而且读的是**登录家长自己的 id** —— 家长 id 不是一个学生 id，
/// 服务端按它过滤就是空集合。所以这里同时钉住「显示当天」「读哪个孩子」
/// 与「入口在哪一页」。
ReadAloudLog _today(String id, {int points = 10, String subject = '英语'}) {
  final now = DateTime.now();
  final at = DateTime(now.year, now.month, now.day, 9, 30)
      .add(Duration(minutes: id.hashCode % 50));
  return ReadAloudLog(
    id: id,
    studentId: 'stu_001',
    subject: subject,
    durationSec: 300,
    startedAt: at.toIso8601String(),
    submittedAt: at.toIso8601String(),
    basePoints: 5,
    points: points,
    dedupeKey: 'stu_001|${at.toIso8601String()}|$subject|self|093000',
  );
}

void main() {
  testWidgets('方块显示当天的次数与时长，右上角有「所有记录」', (tester) async {
    if (Get.isRegistered<ReadAloudController>()) {
      Get.delete<ReadAloudController>(force: true);
    }
    final c = Get.put(ReadAloudController());
    c.logs.assignAll([_today('ra_p1'), _today('ra_p2', subject: '语文')]);

    await tester.pumpWidget(
      const GetMaterialApp(
        // autoLoad:false —— 测试环境没有 sqflite 的真实 IO，让卡片自己去拉
        // 会挂到超时。这里验的是「有这条记录时方块怎么写」。
        home: Scaffold(
          body: ParentReadAloudCard(studentId: 'stu_001', autoLoad: false),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('朗读打卡'), findsOneWidget);
    expect(find.textContaining('今天已朗读 2 次'), findsOneWidget);
    expect(find.text('所有记录 ›'), findsOneWidget);
    // 两条各 5 分钟 = 10 分 00 秒
    expect(find.textContaining('10 分 00 秒'), findsOneWidget);
  });

  testWidgets('别的孩子的记录不算进来（多孩家庭不混算）', (tester) async {
    if (Get.isRegistered<ReadAloudController>()) {
      Get.delete<ReadAloudController>(force: true);
    }
    final c = Get.put(ReadAloudController());
    final other = _today('ra_other');
    c.logs.assignAll([
      ReadAloudLog(
        id: 'ra_other2',
        studentId: 'stu_002',
        subject: other.subject,
        durationSec: 300,
        startedAt: other.startedAt,
        submittedAt: other.submittedAt,
        basePoints: 5,
        points: 10,
      ),
    ]);

    await tester.pumpWidget(
      const GetMaterialApp(
        home: Scaffold(
          body: ParentReadAloudCard(studentId: 'stu_001', autoLoad: false),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('今天还没有朗读'), findsOneWidget);
  });

  testWidgets('没绑定孩子时显示等待态，不因为空 id 去请求', (tester) async {
    if (Get.isRegistered<ReadAloudController>()) {
      Get.delete<ReadAloudController>(force: true);
    }
    Get.put(ReadAloudController());

    await tester.pumpWidget(
      const GetMaterialApp(
        home: Scaffold(body: ParentReadAloudCard(studentId: '')),
      ),
    );
    await tester.pump();

    expect(find.text('还没有绑定孩子'), findsOneWidget);
  });

  testWidgets('历史列表给了 onDelete 才出现删除键（只读场合不留死按钮）', (tester) async {
    final log = _today('ra_p3');

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReadAloudLogsView(logs: [log]),
      ),
    ));
    expect(find.byIcon(Icons.delete_outline), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReadAloudLogsView(
          logs: [log],
          onDelete: (_) async => null,
        ),
      ),
    ));
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
  });

  _sourceContract();
}

// 契约组在 main 末尾被调用（见文件底部），这里先声明。
void _sourceContract() {
  test('源码契约：入口在计划页、不在积分页，且读取按孩子下推', () {
    final plans = File('lib/pages/parent/tabs/plans_tab.dart').readAsStringSync();
    // 「家长看不到」的一半原因是入口根本没挂到他会打开的那一页。
    expect(plans.contains('ParentReadAloudCard('), isTrue);

    final points = File('lib/pages/parent/tabs/points_tab.dart').readAsStringSync();
    // 积分页是「他还有多少分」，不是「今天做了什么」。朗读入口移走后
    // 不应再有一条跳 `/read-aloud-logs` 的旧 ListTile。
    expect(points.contains('read-aloud-logs'), isFalse);

    // 另一半原因是把家长 id 当成学生 id 去查 —— 空集合、不报错。
    final http =
        File('lib/services/http_read_aloud_repository.dart').readAsStringSync();
    expect(http.contains("'studentId': studentId"), isTrue);

    final ctl =
        File('lib/controllers/read_aloud_controller.dart').readAsStringSync();
    expect(ctl.contains('Future<void> loadFor(String studentId)'), isTrue);
  });
}
