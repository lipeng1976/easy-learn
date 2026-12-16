import 'package:easy_learn_app/constants/teacher_tab.dart';
import 'package:easy_learn_app/controllers/classroom_controller.dart';
import 'package:easy_learn_app/pages/teacher/teacher_home_page.dart';
import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/http_classroom_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 老师端菜单统一成「计划页」风格后的版式判据（2026-12-02）。
///
/// 改版最容易翻车的不是颜色，是**嵌套面板在窄屏溢出**：面板里套
/// ExpansionTile + GridView、行尾放两个操作按钮、公告正文两三行 ——
/// 这些在 360~390 宽的手机上会静默黄黑条。溢出在 widget 测试里会抛异常，
/// 所以这里按真机宽度把四个干活菜单各走一遍，异常即红。
///
/// 2026-12-16：底栏加了第五页「我的」（个人信息 / 使用帮助入口）。
/// 它只是一列入口行，没有嵌套面板，版式判据不重复走；
/// 它的入口落点由 `teacher_me_tab_test.dart` 盯。
class _FakeApi extends DataApiClient {
  _FakeApi({this.isHead = true, this.scopeSubject = '', this.rosterSize = 0})
      : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  final bool isHead;
  final String scopeSubject;
  final int rosterSize;

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async {
    switch (path) {
      case '/data/classroom':
        return {
          'items': [
            {
              'id': 'c1',
              'name': '三年级二班',
              'code': 'CS0302',
              'ownerUserId': 't1',
              'memberCount': 3,
              'roleInClass': 'head',
              'requireApproval': true,
            },
            {
              'id': 'c2',
              'name': '三年级三班',
              'code': 'CS0303',
              'ownerUserId': 't1',
              'memberCount': 1,
              'roleInClass': 'teacher',
              'requireApproval': false,
            },
          ],
        };
      case '/data/classroom/members':
        if (rosterSize > 0) {
          return {
            'items': [
              for (var i = 1; i <= rosterSize; i++)
                {
                  'studentId': 's$i',
                  'name': '学生$i',
                  'studentNo': i.toString().padLeft(2, '0'),
                  'gender': i.isOdd ? '男' : '女',
                },
            ],
          };
        }
        return {
          'items': [
            {'studentId': 's1', 'name': '林小宇', 'studentNo': '01', 'gender': '男'},
            {'studentId': 's2', 'name': '欧阳娜娜', 'studentNo': '', 'gender': '女'},
            {'studentId': 's3', 'name': '王小明', 'studentNo': '03', 'gender': ''},
          ],
        };
      case '/data/classroom/teacher':
        return {
          'items': [
            {
              'teacherId': 't2',
              'name': '李老师',
              'subject': '数学',
              'status': 'active',
            },
          ],
        };
      case '/data/classroom/students/pending':
        return {
          'items': [
            {
              'memberId': 'm9',
              'studentId': 's9',
              'name': '新同学',
              'requestedAt': '2026-12-02T01:20:00.000Z',
            },
          ],
        };
      case '/data/classroom/announcement':
        return {
          'items': [
            {
              'id': 'a1',
              'classroomId': 'c1',
              'authorId': 't1',
              'authorName': '张老师',
              'content':
                  '本周三前把数学练习册第 12 页做完，明天课上讲评；'
                  '没带的同学课间来办公室补。',
              'createdAt': '2026-12-02T01:00:00.000Z',
              'expiresAt': '2026-12-09T01:00:00.000Z',
              'expired': false,
            },
            {
              'id': 'a2',
              'classroomId': 'c1',
              'authorId': 't1',
              'authorName': '张老师',
              'content': '周五下午开家长会。',
              'createdAt': '2026-12-01T08:00:00.000Z',
              'expiresAt': '2026-12-01T12:00:00.000Z',
              'expired': true,
            },
          ],
        };
      case '/data/classroom/progress':
        // 服务端按角色剪科目：班主任拿全部，任课老师只拿自己那一科。
        // 客户端不该再做一次科目过滤，所以假接口必须把这件事做在“服务端”。
        final allItems = <Map<String, Object?>>[
          {
            'studentId': 's1',
            'studentName': '林小宇',
            'homeworkId': 'h1',
            'title': '数学练习册第 12 页',
            'subject': '数学',
            'status': 'finished',
            'score': 95,
            'fromClass': true,
          },
          {
            'studentId': 's1',
            'studentName': '林小宇',
            'homeworkId': 'h2',
            'title': '英语单词抄写',
            'subject': '英语',
            'status': 'submitted',
          },
          {
            'studentId': 's2',
            'studentName': '欧阳娜娜',
            'homeworkId': 'h3',
            'title': '语文预习',
            'subject': '语文',
            'status': 'pending',
          },
          {
            'studentId': 's3',
            'studentName': '王小明',
            'homeworkId': 'h4',
            'title': '数学口算',
            'subject': '数学',
            'status': 'finished',
          },
        ];
        return {
          'day': '2026-12-02',
          'isHead': isHead,
          'scopeSubject': scopeSubject,
          'items': isHead
              ? allItems
              : allItems.where((x) => x['subject'] == scopeSubject).toList(),
        };
    }
    return {'items': <dynamic>[]};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(Get.reset);

  Future<void> pumpPhone(
    WidgetTester tester, {
    bool isHead = true,
    String scopeSubject = '',
    int rosterSize = 0,
  }) async {
    Get.put(
      ClassroomController(
        repository: HttpClassroomRepository(
          _FakeApi(
            isHead: isHead,
            scopeSubject: scopeSubject,
            rosterSize: rosterSize,
          ),
        ),
      ),
    );
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const GetMaterialApp(home: TeacherHomePage()));
    await tester.pumpAndSettle();
  }

  testWidgets('老师端有帮助入口，从「我的」tab 点开进 /help', (tester) async {
    // 自己完整挂一次带路由的 app：pumpPhone 只挂 home，
    // 再 pumpWidget 替换时 Get 的导航状态不干净，路由会静默失败。
    Get.put(
      ClassroomController(
        repository: HttpClassroomRepository(_FakeApi()),
      ),
    );
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GetMaterialApp(
      home: const TeacherHomePage(),
      getPages: <GetPage>[
        GetPage(
          name: '/help',
          page: () => Scaffold(
            appBar: AppBar(title: const Text('使用帮助')),
          ),
        ),
      ],
    ));
    await tester.pumpAndSettle();

    // 2026-12-16：帮助入口从常驻班级条迁进底栏第五页「我的」。
    // 这里仍按 icon 定位而不是文案 —— 列表里本来就有一行「使用帮助」。
    expect(find.byIcon(Icons.help_outline), findsNothing,
        reason: '入口已迁走，班级页上不该再有第二个');
    await tester.tap(find.byIcon(TeacherTab.me.icon));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.help_outline), findsOneWidget,
        reason: '老师视角的手册写了却没入口，等于没写');
    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pumpAndSettle();
    expect(find.text('使用帮助'), findsOneWidget,
        reason: '帮助按钮必须真的打开帮助页');
  });

  testWidgets('班级页：大标题、分组面板与彩色概况卡都在，且不溢出', (tester) async {
    await pumpPhone(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('我的班级'), findsOneWidget);
    expect(find.text('本班概况'), findsOneWidget);
    expect(find.text('待确认的学生申请'), findsOneWidget);
    // 两个班都在同一块面板里，选中行右侧是勾而不是箭头。
    // 常驻条也会显示当前班名 —— 各一份是有意为之：条上给「现在在看哪班」，
    // 面板给「我有哪些班、可以点哪个」。少一份就是其中一处没渲染。
    expect(find.text('三年级二班'), findsNWidgets(2));
    // 另一个班只在面板里：常驻条只显示「现在在看哪个班」。
    expect(find.text('三年级三班'), findsOneWidget);
  });

  testWidgets('作业检查：面板式班级/科目/完成状态与分组结果不溢出', (tester) async {
    await pumpPhone(tester);
    await tester.tap(find.byIcon(Icons.fact_check_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('科目（可多选）'), findsOneWidget);
    // 旧的四组展开面板不能回来：它把下面的完成情况挤到屏幕外。
    expect(find.textContaining('主科（'), findsNothing);
    expect(find.text('不选任何科目 = 全部科目'), findsNothing);
    // 旧版四组展开面板近 350px，会把完成情况挤到屏幕外；压扁后必须很矮。
    final pickerBox = tester.renderObject<RenderBox>(
      find.byKey(const Key('subject-picker')),
    );
    expect(pickerBox.size.height, lessThan(160));

    // 科目是白底浅线小框、字号收小；完成状态是紧凑 chip。
    // 这两条盯的是「框住 + 变小」，改回 16 号大 Checkbox 那版会立刻红。
    for (final subject in ['语文', '数学', '英语']) {
      final box = tester.widget<Text>(find.text(subject).first);
      expect(box.style?.fontSize, lessThanOrEqualTo(13));
    }

    // 页面是懒构建的 ListView：下面的分组不滚出来根本不会创建，
    // 所以先滚到目标再断言（不是「找不到就等于没渲染」）。
    Future<void> scrollTo(String text) async {
      await tester.scrollUntilVisible(
        find.text(text),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    await scrollTo('完成状态');
    expect(tester.takeException(), isNull);
    expect(find.text('全部完成'), findsOneWidget);
    expect(find.text('有未完成'), findsOneWidget);
    final chip = tester.widget<Text>(find.text('全部完成'));
    expect(chip.style?.fontSize, lessThanOrEqualTo(13));

    await scrollTo('林小宇');
    expect(tester.takeException(), isNull);
    // 每个学生一条彩边小卡：姓名 + 哪几科没完成，不再把作业逐条摊在列表里。
    expect(find.text('未完成：英语'), findsOneWidget);

    // 点学生进详情，明细页才回答「哪一份、什么状态」。
    await tester.tap(find.text('林小宇'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('作业明细'), findsWidgets);
    expect(find.text('数学 · 数学练习册第 12 页'), findsOneWidget);
    expect(find.text('英语 · 英语单词抄写'), findsOneWidget);
    expect(find.text('还有 1 科没完成：英语'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await scrollTo('欧阳娜娜');
    expect(tester.takeException(), isNull);
    expect(find.text('未完成：语文'), findsOneWidget);

    await scrollTo('王小明');
    expect(tester.takeException(), isNull);
    expect(find.text('完成'), findsOneWidget);
  });

  testWidgets('任课老师：作业检查不显示科目选择框，只看自己负责的科目', (tester) async {
    await pumpPhone(tester, isHead: false, scopeSubject: '数学');
    await tester.tap(find.byIcon(Icons.fact_check_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 科目范围是服务端按角色定好的；任课老师不需要、也不该看到这个大面板。
    expect(find.text('科目（可多选）'), findsNothing);
    expect(find.textContaining('任课老师 · 仅数学'), findsOneWidget);

    // 假接口已按数学剪过数据；明细里只剩自己的科目，别的科目不该漏进来。
    await tester.tap(find.text('林小宇'));
    await tester.pumpAndSettle();
    expect(find.text('数学 · 数学练习册第 12 页'), findsOneWidget);
    expect(find.text('英语 · 英语单词抄写'), findsNothing);
    expect(find.text('语文 · 语文预习'), findsNothing);
  });

  testWidgets('公告页：发布块与正文多行的公告行都不溢出', (tester) async {
    await pumpPhone(tester);
    await tester.tap(find.byIcon(Icons.campaign_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('发布公告'), findsOneWidget);
    expect(find.text('发布到班级'), findsOneWidget);
    // 有效期是必选项：四个天数必须都在，默认 7 天。
    expect(find.text('有效期'), findsOneWidget);
    for (final label in ['1 天', '3 天', '7 天', '30 天']) {
      expect(find.text(label), findsOneWidget, reason: '$label 是可选的公告有效期');
    }
    // 当前与历史分开：过期的那条不再混在「当前公告」里。
    expect(find.text('当前公告'), findsOneWidget);
    // 历史段在下面，ListView 懒构建：不滚过去它根本不存在（见本文件头部的坑）。
    await tester.scrollUntilVisible(
      find.text('历史公告'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('周五下午开家长会。'), findsOneWidget);
    expect(find.textContaining('· 已过期'), findsOneWidget);
    expect(find.text('撤回'), findsWidgets);
  });

  testWidgets('花名册：表格单元学号在名前、按性别上底色，班主任点格子改学号', (tester) async {
    await pumpPhone(tester);
    await tester.tap(find.byIcon(Icons.people_outline));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('班级花名册'), findsOneWidget);
    expect(find.text('01 林小宇'), findsOneWidget);
    expect(find.text('— 欧阳娜娜'), findsOneWidget);
    expect(find.text('03 王小明'), findsOneWidget);
    // 旧版两行彩框小卡、三个「改学号」按钮都不要再回来。
    expect(find.text('林小宇'), findsNothing);
    expect(find.text('未设学号'), findsNothing);
    expect(find.text('改学号'), findsNothing);
    expect(
      find.ancestor(
        of: find.text('01 林小宇'),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.color == rosterCellBackground('男'),
        ),
      ),
      findsOneWidget,
      reason: '男生单元格必须是浅蓝底（2026-12-16 改色前是浅绿）',
    );
    expect(
      find.ancestor(
        of: find.text('— 欧阳娜娜'),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.color == rosterCellBackground('女'),
        ),
      ),
      findsOneWidget,
      reason: '女生单元格必须是浅红底（2026-12-16 改色前是浅粉）',
    );

    // 点表格单元能开改学号弹窗（只验能打开，关闭动作不在此测试范围）。
    await tester.tap(find.text('01 林小宇'));
    await tester.pumpAndSettle();
    expect(find.text('设置 林小宇 的学号'), findsOneWidget);
  });

  testWidgets('花名册：接近 50 人仍是紧凑表格，不溢出', (tester) async {
    await pumpPhone(tester, rosterSize: 50);
    await tester.tap(find.byIcon(Icons.people_outline));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('50 人'), findsOneWidget);
    expect(find.text('01 学生1'), findsOneWidget);
    expect(find.text('50 学生50'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('02 学生2'),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.color == rosterCellBackground('女'),
        ),
      ),
      findsOneWidget,
    );
  });
}
