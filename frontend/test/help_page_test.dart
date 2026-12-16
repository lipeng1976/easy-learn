import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/shared/help_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  Future<void> pumpHelp(WidgetTester tester, {String role = 'student'}) async {
    // 🔴 Get.put 遇到已注册的同类型会**复用旧实例**：不先清掉的话，
    // 第二条用例传 role='teacher' 拿到的还是第一条的 student，视角判据全错。
    Get.reset();
    // 帮助页会根据当前角色选默认视角，所以要先注册一个 AuthController。
    Get.put(
      AuthController(
        initialUser: UserModel(
          id: 'u1',
          name: '小明',
          phone: '13800000000',
          role: role,
          avatar: '',
        ),
      ),
    );
    await tester.pumpWidget(const GetMaterialApp(home: HelpPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// 帮助页是 ListView（懒构建），视口外的条目根本没 build。
  /// 「内容存在」的判据必须边滚边找。
  ///
  /// 🔴 双向滚：前面的循环可能已经滚到底，此时再找靠前的章节（如状态图、
  /// 权限边界）就永远找不到。先往下、再往上，两遍覆盖整页。
  Future<bool> scrollUntilFound(WidgetTester tester, Finder finder) async {
    final list = find.byType(ListView).first;
    for (var dir = 0; dir < 2; dir++) {
      final offset = dir == 0 ? const Offset(0, -320) : const Offset(0, 320);
      for (var i = 0; i < 45; i++) {
        if (finder.evaluate().isNotEmpty) return true;
        await tester.drag(list, offset);
        await tester.pump(const Duration(milliseconds: 120));
      }
    }
    return finder.evaluate().isNotEmpty;
  }

  testWidgets('学生手册讲全了结伴→作业→计时→计划→复习→心愿', (tester) async {
    await pumpHelp(tester);

    // 结伴与日常流程的章节标题都在（首屏就能看到的几个）。
    expect(find.text('第一步：和家长结伴'), findsOneWidget);

    final checks = <String, bool>{};
    for (final title in [
      '哪些作业要 AI 批改，哪些只记完成',
      '写作业时：开专注计时',
      '计划和锻炼：家长布置，你来打卡',
      '复习：错题本的完整闭环',
      '心愿与积分',
    ]) {
      checks[title] = await scrollUntilFound(tester, find.text(title));
    }
    for (final entry in checks.entries) {
      expect(entry.value, isTrue, reason: '缺章节：${entry.key}');
    }

    // 四个状态 + 毕业规则（滚到复习章附近）。
    final statesFound = await scrollUntilFound(tester, find.text('已掌握'));
    expect(statesFound, isTrue, reason: '错题状态流转图缺「已掌握」');
    final streakFound =
        await scrollUntilFound(tester, find.textContaining('连续两轮'));
    expect(streakFound, isTrue, reason: '毕业规则「连续两轮」没找到');
  });

  testWidgets('顶部可切到家长视角', (tester) async {
    await pumpHelp(tester);

    expect(find.text('家长视角'), findsOneWidget);
    await tester.tap(find.text('家长视角'));
    await tester.pump(const Duration(milliseconds: 100));

    // 家长版的章节标题。
    expect(find.text('和孩子结伴'), findsOneWidget);
    final found = await scrollUntilFound(
      tester,
      find.text('看懂错题本：孩子的复习闭环'),
    );
    expect(found, isTrue, reason: '家长视角缺错题本章节');
  });

  testWidgets('FAQ 默认收起，点开后能看到答案', (tester) async {
    await pumpHelp(tester);

    // 切到家长视角（FAQ 在家长版）。
    await tester.tap(find.text('家长视角'));
    await tester.pump(const Duration(milliseconds: 100));

    const q = '孩子导出卷子后，「待复习」里的题怎么不见了？';
    final foundQ = await scrollUntilFound(tester, find.text(q));
    expect(foundQ, isTrue, reason: 'FAQ 问题没找到');
    expect(find.textContaining('它们进了「复习中」'), findsNothing);

    // 确保问题文本完整落在视口内再点（否则 tap 点不到、只打警告）。
    await tester.ensureVisible(find.text(q));
    await tester.pumpAndSettle();
    await tester.tap(find.text(q));
    await tester.pumpAndSettle();

    expect(find.textContaining('它们进了「复习中」'), findsOneWidget);
  });

  testWidgets('学生和家长手册都有「使用场景 / 使用过程」总览', (tester) async {
    await pumpHelp(tester);
    // 学生视角首屏就是场景总览。
    expect(find.text('这份手册给谁 · 什么时候用'), findsOneWidget);
    expect(find.textContaining('每天放学'), findsWidgets);

    await tester.tap(find.text('家长视角'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('这份手册给谁 · 什么时候用'), findsOneWidget);
    // 家长视角补了「今天练什么」的完整流程。
    final drill = await scrollUntilFound(
      tester,
      find.text('今天练什么：配一次，每天点一下'),
    );
    expect(drill, isTrue, reason: '家长手册缺「今天练什么」使用过程');
    final random = await scrollUntilFound(tester, find.textContaining('随机出题'));
    expect(random, isTrue, reason: '家长手册没讲数学色块的「随机出题」');
  });

  testWidgets('老师登录默认进老师视角，五个菜单与权限边界都写清', (tester) async {
    await pumpHelp(tester, role: 'teacher');

    // 默认就是老师视角，不是被旧写法 role != 'parent' 判成学生。
    expect(find.text('这份手册给谁 · 什么场景下用'), findsOneWidget);
    expect(find.text('第一步：和家长结伴'), findsNothing);

    // 2026-12-16：老师端补了底栏第五页「我的」，手册里的菜单口径必须跟着改。
    // 写死「五个菜单」而不是 contains('我的') —— 手册说四个、底栏是五个，
    // 这种不一致光看代码看不出来，只有把文案钉住才会红。
    expect(
      find.textContaining('底部五个菜单'),
      findsOneWidget,
      reason: '老师手册仍在说「底部四个菜单」，与底栏五页不符',
    );
    expect(find.textContaining('底部四个菜单'), findsNothing);

    final titles = <String>[
      '① 建班与进班',
      '② 每天看作业完成情况',
      '③ 发公告（只有班主任能发）',
      '④ 花名册：名单、学号、性别底色',
    ];
    for (final title in titles) {
      expect(await scrollUntilFound(tester, find.text(title)), isTrue,
          reason: '老师视角缺章节：$title');
    }
    // 权限边界与三态口径是最容易被写漏的两条。
    expect(await scrollUntilFound(tester, find.textContaining('完成待修改')), isTrue,
        reason: '老师手册没讲清「完成待修改算完成」');
    expect(await scrollUntilFound(tester, find.textContaining('看不到班里孩子的分数')), isTrue,
        reason: '老师手册漏了权限边界');
  });

  testWidgets('顶部三视角可互相切换', (tester) async {
    await pumpHelp(tester, role: 'teacher');
    expect(find.text('老师视角'), findsOneWidget);

    await tester.tap(find.text('学生手册'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('第一步：和家长结伴'), findsOneWidget);

    await tester.tap(find.text('老师视角'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('① 建班与进班'), findsOneWidget);
  });
}
