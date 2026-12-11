import 'package:easy_learn_app/constants/app_colors.dart';
import 'package:easy_learn_app/controllers/read_aloud_controller.dart';
import 'package:easy_learn_app/widgets/dictation_card.dart';
import 'package:easy_learn_app/widgets/parent_read_aloud_card.dart';
import 'package:easy_learn_app/widgets/read_aloud_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 计划页两个日常入口卡（朗读打卡 / 听写）的判据。
///
/// 两块上下挨着出现、都是「今天要做的几分钟小事」，之前都套默认灰边、
/// 标题同样粗细，只能逐字读标题才知道哪个是哪个。产品口径（2026-12-11）：
/// **两个标题加粗，两块用不同颜色的边框区分**（朗读=绿，听写=紫）。
///
/// 判据直接量边框颜色与字重 —— 改回灰边或常规字重就会红。
int _borderedWith(WidgetTester tester, Color color) => tester
    .widgetList<Container>(find.byType(Container))
    .where((c) {
      final d = c.decoration;
      if (d is! BoxDecoration) return false;
      final border = d.border;
      return border is Border && border.top.color == color;
    })
    .length;

FontWeight? _weightOf(WidgetTester tester, String label) =>
    tester.widget<Text>(find.text(label)).style?.fontWeight;

void main() {
  tearDown(Get.reset);

  testWidgets('学生端：朗读绿框、听写紫框，标题都加粗', (tester) async {
    Get.put(ReadAloudController());
    await tester.pumpWidget(
      const GetMaterialApp(
        home: Scaffold(
          body: Column(
            children: [ReadAloudCard(), SizedBox(height: 12), DictationCard()],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(_weightOf(tester, '朗读打卡 · 英语 / 语文'), FontWeight.w700);
    expect(_weightOf(tester, '听写 · 语文 / 英语'), FontWeight.w700);
    expect(_borderedWith(tester, AppColors.readAloud), 1,
        reason: '朗读卡要有自己的绿色边框');
    expect(_borderedWith(tester, AppColors.dictation), 1,
        reason: '听写卡要有自己的紫色边框');
    expect(AppColors.readAloud == AppColors.dictation, false);
  });

  testWidgets('家长端：朗读方块也是绿框、标题加粗，与听写卡区分', (tester) async {
    Get.put(ReadAloudController());
    await tester.pumpWidget(
      const GetMaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ParentReadAloudCard(studentId: 'stu_001', autoLoad: false),
              SizedBox(height: 12),
              DictationCard(),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(_weightOf(tester, '朗读打卡'), FontWeight.w700);
    expect(_weightOf(tester, '听写 · 语文 / 英语'), FontWeight.w700);
    expect(_borderedWith(tester, AppColors.readAloud), 1);
    expect(_borderedWith(tester, AppColors.dictation), 1);
  });
}
