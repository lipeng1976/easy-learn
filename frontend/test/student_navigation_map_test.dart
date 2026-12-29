import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:easy_learn_app/constants/student_tab.dart';
import 'package:easy_learn_app/models/notification_model.dart';

/// 2026-12-14 学生端 6 tab → 5 tab 的「不遗失功能」判据。
///
/// 光看「5 个 tab 全绿」证明不了任何东西：入口被悄悄删掉时也是绿的。
/// 所以这里盯三件会静默出错的事：
///   ① 旧 6 个页面组件在新结构里仍有引用；
///   ② app.dart 的 32 条命名路由一条不少（基线 28 + 3 个二级入口 + 设置页）；
///   ③ 所有按旧下标跳转的地方都改成单一真值，且首页第一动作真的是登记作业。
String read(String path) => File(path).readAsStringSync();

void main() {
  group('学生端 5 tab 单一真值', () {
    test('tab 顺序 / 标签 / 标题与规格一致', () {
      expect(StudentTab.values.map((t) => t.name).toList(), [
        'homework',
        'boost',
        'review',
        'wish',
        'me',
      ]);
      expect(StudentTab.values.map((t) => t.label).toList(), [
        '作业',
        '提升',
        '复习',
        '心愿',
        '我的',
      ]);
      expect(StudentTab.homework.title, '今天的作业');
      expect(studentBoostTabIndex, 1);
    });

    test('通知类型落到新 tab，运动 / 学习计划都进提升', () {
      expect(studentTabIndexForNotification(NotificationType.homework), 0);
      expect(studentTabIndexForNotification(NotificationType.workout), 1);
      expect(studentTabIndexForNotification(NotificationType.studyPlan), 1);
      expect(studentTabIndexForNotification(NotificationType.review), 2);
      expect(studentTabIndexForNotification(NotificationType.wish), 3);
      // 口径不变：这三类只标已读，不给一个「看起来接近」的落点。
      for (final t in [
        NotificationType.dailyComment,
        NotificationType.relationship,
        NotificationType.system,
      ]) {
        expect(studentTabIndexForNotification(t), isNull);
      }
    });
  });

  group('不遗失功能：路由清单', () {
    test('app.dart 的 32 条命名路由一条不少', () {
      final src = read('lib/app.dart');
      final routes = RegExp(r"name:\s*'(/[a-z-]+)'")
          .allMatches(src)
          .map((m) => m.group(1)!)
          .toSet();
      const expected = {
        // 原有 28 条（还原点 ui-style-20261214 时的基线）
        '/login', '/register', '/sms-login', '/forgot-password',
        '/student-home', '/parent-home', '/teacher-home', '/notifications',
        '/daily-drill', '/binding', '/chat', '/profile', '/ima-settings',
        '/checkin', '/checkin-subject', '/checkin-setup', '/reading',
        '/reading-setup', '/reading-logs', '/read-aloud', '/read-aloud-logs',
        '/word-drill', '/word-scope', '/subject-scope', '/word-daily-logs',
        '/dictation', '/help', '/ai-observe',
        // 6→5 收敛后新增的 3 个二级入口（AuthGuard 与其他页面一致）
        '/boost-workout', '/boost-plan', '/classroom',
        // 12-14 二次决策：「我的 > 设置」聚合页
        '/settings',
        // 12-25 萌宠从个人信息页独立出来：「我的」tab 的单独菜单
        '/pet-center',
      };
      expect(routes.length, 33);
      expect(routes.difference(expected), isEmpty,
          reason: '出现了清单外的路由，先确认是不是该进清单');
      expect(expected.difference(routes), isEmpty, reason: '有路由被删了');
      // 新增五条必须和别的受保护页面一样挂守卫。
      for (final r in [
        '/boost-workout',
        '/boost-plan',
        '/classroom',
        '/settings',
        '/pet-center',
      ]) {
        final i = src.indexOf("name: '$r'");
        expect(i, greaterThan(-1), reason: '$r 不见了');
        final tail = src.substring(i, (i + 220).clamp(0, src.length).toInt());
        expect(tail.contains('AuthGuard()'), isTrue,
            reason: '$r 没挂 AuthGuard');
      }
    });
  });

  group('不遗失功能：旧页面仍在、只是换了入口', () {
    test('首页 5 个页面与 tab 枚举同序', () {
      final src = read('lib/pages/student/student_home_page.dart');
      final body = src.substring(src.indexOf('final List<Widget> pages'));
      final names = ['HomeworkTab()', 'BoostTab()', 'ReviewTab()', 'WishTab()', 'MeTab()'];
      var last = -1;
      for (final n in names) {
        final i = body.indexOf(n);
        expect(i, greaterThan(last), reason: '$n 缺失或顺序不对');
        last = i;
      }
      expect(src.contains('for (final tab in StudentTab.values)'), isTrue,
          reason: '底栏标签要由单一真值生成');
    });

    test('旧的运动 / 计划 / 班级三个页面组件都还有引用', () {
      final boost = read('lib/pages/student/tabs/boost_tab.dart');
      final plan = read('lib/pages/student/tabs/plan_tab.dart');
      final workoutCard = read('lib/pages/student/widgets/workout_entry_card.dart');
      final me = read('lib/pages/student/tabs/me_tab.dart');
      final app = read('lib/app.dart');
      // 提升页现在直接铺开计划内容（不是入口页），运动入口作为一张卡
      // 提到 widgets/workout_entry_card.dart —— 两处都要盯，否则会静默丢功能。
      expect(boost.contains('const PlanTab(showWorkoutEntry: true)'), isTrue,
          reason: '提升页必须直接铺开计划页，且带上运动入口');
      expect(plan.contains('if (widget.showWorkoutEntry)'), isTrue,
          reason: '运动入口卡由计划页按开关插入，单独进计划页时不显示');
      expect(workoutCard.contains("Get.toNamed('/boost-workout')"), isTrue,
          reason: '运动页不能丢：入口从提升页挪到了这张公共卡');
      expect(app.contains('const WorkoutTab()'), isTrue,
          reason: '运动页不能丢');
      expect(me.contains('const ClassroomTab()'), isTrue,
          reason: '班级页（公告/发布/接收）不能丢');
      expect(me.contains("Get.toNamed('/classroom')"), isTrue);
      // 顶栏收进来的四个图标，在「我的」页必须各有一个入口。
      // 2026-12-25 起「萌宠」也长在「我的」tab（与个人信息并列），
      // 入口从个人信息页搬到了这里 —— 判据同步钉住。
      for (final route in [
        '/profile',
        '/binding',
        '/chat',
        '/help',
        '/pet-center',
      ]) {
        expect(me.contains("Get.toNamed('$route')"), isTrue,
            reason: '$route 在「我的」页没有落点');
      }
      expect(read('lib/pages/student/student_home_page.dart')
              .contains("Get.toNamed('/binding')"), isFalse,
          reason: '顶栏不该再摆着已经收进「我的」的图标');
    });
  });

  group('不遗失功能：旧下标跳转与首页第一动作', () {
    test('按旧下标跳转的地方全部改成单一真值', () {
      final home = read('lib/pages/student/tabs/homework_tab.dart');
      final notifications = read('lib/pages/shared/notifications_page.dart');
      // 只看代码行：文档注释里引用了「原来写死 3」这句历史，全文 contains 会假红。
      String codeOnly(String src) => src
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      final homeCode = codeOnly(home);
      final notifyCode = codeOnly(notifications);
      expect(homeCode.contains('currentTabIndex.value = studentBoostTabIndex'), isTrue);
      expect(homeCode.contains('currentTabIndex.value = 3'), isFalse,
          reason: '6→5 后 3 是心愿，写死 3 会静默跳错页');
      expect(notifyCode.contains('studentTabIndexForNotification(type)'), isTrue);
      expect(notifyCode.contains('NotificationType.homework => 0'), isFalse,
          reason: '通知页不该再有一份硬编码映射');
    });

    test('首页第一屏是登记作业，日历和概览都在其后', () {
      final src = read('lib/pages/student/tabs/homework_tab.dart');
      final build = src.substring(src.indexOf('Widget build(BuildContext context)'));
      final entry = build.indexOf("'今天老师布置了什么？'");
      expect(entry, greaterThan(-1), reason: '作业录入主行动卡不见了');
      expect(entry, lessThan(build.indexOf('_TodayPlanCheckinBanner(controller: controller)')));
      expect(entry, lessThan(build.indexOf('_DailySummaryCard(')));
      expect(entry, lessThan(build.indexOf("'学习日历'")));
      // 按钮与回调保持原样，只挪位置。
      expect(build.contains('_showHomeworkForm('), isTrue);
      expect(build.contains('_recognizeAndImport('), isTrue);
      expect(build.contains('openHomeworkSubmitSheet('), isTrue,
          reason: '提交作业仍是首页作业卡上的动作');
    });

    test('复习页新增三步流程卡，原四态分段与资料区仍在', () {
      final src = read('lib/pages/student/tabs/review_tab.dart');
      expect(src.contains('_ReviewFlowCard('), isTrue);
      expect(src.contains('一道错题，三步彻底解决'), isTrue);
      expect(src.contains('_segmentStates'), isTrue);
      expect(src.contains('_OverviewCard('), isTrue);
      expect(src.contains('_paperSection()'), isTrue);
      expect(src.contains('错 ≥3 次需连续 2 轮通过'), isTrue);
    });
  });
}
