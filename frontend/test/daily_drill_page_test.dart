import 'package:easy_learn_app/constants/app_colors.dart';
import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/drill_controller.dart';
import 'package:easy_learn_app/data/drill_bank.dart';
import 'package:easy_learn_app/models/drill_question.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/repositories/drill_repository.dart';
import 'package:easy_learn_app/pages/student/daily_drill_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/db_test_helper.dart';

/// 学生端「今日概念训练」的**作答判据**：点选项，界面到底认不认。
///
/// ## 虫子原话（2026-12-16）
/// 「每次点击选项答案没有反应，退出后重新进，发现上次点击的被选上了，
///   但是后面的题目依旧无法点击」
///
/// 这条描述把根因掐得很死：**写在磁盘上成功、当次界面没重建、重进才看到**。
/// 所以判据不能只断言 `controller.chosen`（bug 在的时候它本来就是对的），
/// 必须真点一次，然后断言**底部「已答 x/6」前进 + 选项底色变了**。
///
/// 第二、三条针对「后面的题目依旧无法点击」：连点两题，进度必须到 2/6；
/// 以及「计划页先 load 一次 → 进本页再 load 一次」的并发窗口。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.testMode = true;
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000001',
      role: 'student',
      avatar: '',
    );
    registerStubDrillController();
  });

  tearDown(Get.reset);

  Future<void> pumpPage(WidgetTester tester) async {
    // 六道题一屏放下，免得「第二题点不动」看起来像「控件被裁掉」。
    tester.view.physicalSize = const Size(900, 4200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const GetMaterialApp(home: DailyDrillPage()));
    await tester.pumpAndSettle();
  }

  /// 选项 InkWell 按「第几题 × 第几项」排布，ListView 里共 6×4 个。
  Finder options(WidgetTester tester) => find.descendant(
        of: find.byType(ListView),
        matching: find.byType(InkWell),
      );

  Color? optionColor(WidgetTester tester, int questionIndex, int optionIndex) {
    final ink = tester.widget<InkWell>(
      options(tester).at(questionIndex * 4 + optionIndex),
    );
    final box = tester.widget<Container>(
      find.descendant(of: find.byWidget(ink), matching: find.byType(Container)).first,
    );
    return (box.decoration as BoxDecoration?)?.color;
  }

  testWidgets('点第 1 题选项 → 计数前进、选项变色', (tester) async {
    await pumpPage(tester);

    expect(options(tester), findsNWidgets(24));
    expect(find.text('已答 0/6'), findsOneWidget);
    expect(optionColor(tester, 0, 0), AppColors.background);

    await tester.tap(options(tester).at(0));
    await tester.pump();

    // 先证明「写路径是好的」：chosen 里已经有值（对应虫子「重进后看到选上了」）。
    // 若这里就空，说明 tap 没打中，下面的 UI 断言红得没意义。
    expect(Get.find<DrillController>().chosen.length, 1,
        reason: '写路径必须成功；否则本用例抓的是手势问题而非刷新问题');
    expect(find.text('已答 1/6'), findsOneWidget,
        reason: '点了选项底部进度必须动；不动就是「点了没反应」');
    expect(optionColor(tester, 0, 0), AppColors.primary.withValues(alpha: 0.08));
    expect(optionColor(tester, 0, 1), AppColors.background);
  });

  testWidgets('重进页面：库里有今天的记录 → 直接看结果，不是空白答题页', (tester) async {
    // 虫子描述的后半句「退出后重进发现上次点的被选上了」：写路径确实成功了。
    // 这一条把「还原态」钉住 —— 重进必须显示结果卡（含「你选的」），
    // 而不是又给一组空白题；否则孩子会把「重进才看到」误认为「刚才能点」。
    final first = kDrillBank.first;
    Get.delete<DrillController>(force: true);
    Get.put(DrillController(
      repository: _HistoryRepo([
        DrillAnswer(
          id: 'drill_reenter_${first.id}',
          studentId: 'stu_001',
          questionId: first.id,
          pattern: first.pattern,
          knowledge: first.knowledge,
          tier: first.tier,
          chosenIndex: 0,
          correct: 0 == first.answerIndex,
          date: '2026-10-26',
          createdAt: DateTime(2026, 10, 26, 9),
        ),
      ]),
      mistakeWeightsLoader: () => Future.value(const <String, int>{}),
      now: () => DateTime(2026, 10, 26),
    ));

    await pumpPage(tester);

    expect(find.textContaining('已提交：答对'), findsOneWidget,
        reason: '有今天的作答记录，重进应直接显示结果卡');
    expect(find.text('你选的：'), findsWidgets);
    // 还原态不该再给出可点的选项 —— 这正是「当时没反应、重进才看到」的分界。
    expect(options(tester), findsNothing);
  });

  testWidgets('连点两题 → 已答 2/6（正对「后面的题目依旧无法点击」）', (tester) async {
    await pumpPage(tester);

    await tester.tap(options(tester).at(0));
    await tester.pump();
    expect(find.text('已答 1/6'), findsOneWidget);

    await tester.tap(options(tester).at(4));
    await tester.pump();

    expect(find.text('已答 2/6'), findsOneWidget,
        reason: '重进后上一题的选择在，但后面题目点不动 —— 第二题必须能选上');
  });
}

/// 带回今天作答记录的仓库：用来验还原态（重进看结果，不再给空白题）。
class _HistoryRepo implements DrillRepository {
  const _HistoryRepo(this.answers);

  final List<DrillAnswer> answers;

  @override
  Future<List<DrillAnswer>> queryDrillAnswers({
    required String studentId,
    int limit = 300,
  }) =>
      Future.value(answers);

  @override
  Future<void> insertDrillAnswers(List<DrillAnswer> answers) => Future.value();
}
