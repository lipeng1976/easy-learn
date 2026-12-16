import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/classroom_controller.dart';
import 'package:easy_learn_app/models/classroom_model.dart';
import 'package:easy_learn_app/models/subject_scope.dart';
import 'package:easy_learn_app/pages/teacher/teacher_home_page.dart';
import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/http_classroom_repository.dart';

/// 班级功能客户端判据（迁移 036）。
///
/// 重点盯两处**写错不报错**的地方：
///  ① 收件箱 join 出来的是 `shareId`，分享模型读的是 `id` —— 漏了映射，
///     卡片上显示的分享 id 是空串，点接受时服务端收到 receiptId 还能工作，
///     但任何按 shareId 的跳转都静默失效；
///  ② 状态词必须与服务端 `vocab.js` 逐字一致。写错时列表永远空着，不报错。
void main() {
  test('入班认证：开关与申请结果按服务端字段解析，pending 不等于已在班里', () {
    final room = ClassroomModel.fromMap({
      'id': 'cls_1',
      'name': '四年级二班',
      'code': 'CS240601',
      'ownerUserId': 'tea_1',
      'memberCount': 3,
      'roleInClass': 'head',
      'requireApproval': true,
    });
    expect(room.requireApproval, true, reason: '班主任打开后应回显开关');
    expect(
      ClassroomModel.fromMap({'requireApproval': false}).requireApproval,
      false,
      reason: '老班默认不需要认证',
    );

    final waiting = ClassJoinResult.fromMap({
      'joined': true,
      'inClass': false,
      'pending': true,
      'status': 'pending',
      'classroom': room.toMap(),
    });
    expect(waiting.joined, true, reason: '申请行确实建成功了');
    expect(waiting.inClass, false, reason: '待审时不能当成已加入，否则孩子以为进班了');
    expect(waiting.pending, true);
    expect(waiting.classroom?.requireApproval, true);

    final repeated = ClassJoinResult.fromMap({
      'joined': false,
      'inClass': true,
      'pending': false,
      'status': 'active',
    });
    expect(repeated.inClass, true, reason: '重复申请 joined=false 但人确实在班里');
  });

  test('收件箱行：shareId 映射成分享的 id，状态与来源信息完整', () {
    final item = ClassInboxItemModel.fromMap({
      'receiptId': 'rcp_1',
      'shareId': 'shr_1',
      'status': 'pending',
      'acceptedHomeworkId': '',
      'title': '今天的数学',
      'subject': '数学',
      'senderName': '小明',
      'senderId': 'stu_1',
      'classroomId': 'cls_1',
      'classroomName': '四年级二班',
      'summary': '第 1-3 题',
      'createdAt': '2026-12-02T01:00:00.000Z',
    });

    expect(item.receiptId, 'rcp_1');
    expect(item.shareId, 'shr_1');
    expect(item.share.id, 'shr_1', reason: '分享 id 必须从 shareId 取，否则详情跳转会落空');
    expect(item.share.classroomName, '四年级二班');
    expect(item.share.title, '今天的数学');
    expect(item.isPending, isTrue);
  });

  test('状态词与服务端逐字一致：accepted / ignored 不再算待处理', () {
    final accepted = ClassInboxItemModel.fromMap({
      'receiptId': 'rcp_2',
      'shareId': 'shr_2',
      'status': 'accepted',
      'acceptedHomeworkId': 'hw_2',
      'title': '语文',
    });
    final ignored = ClassInboxItemModel.fromMap({
      'receiptId': 'rcp_3',
      'shareId': 'shr_3',
      'status': 'ignored',
      'title': '英语',
    });

    expect(accepted.isAccepted, isTrue);
    expect(accepted.isPending, isFalse);
    expect(accepted.acceptedHomeworkId, 'hw_2');
    expect(ignored.isPending, isFalse);
    expect(ignored.isAccepted, isFalse);
    // 上行词不能自造"agree"/"skip"：服务端会 400，界面却只显示一句失败。
    expect(ClassInboxAction.accepted.wire, 'accepted');
    expect(ClassInboxAction.ignored.wire, 'ignored');
  });

  test('班级行：班主任/任课老师/学生是同一个班的三种关系，不是三种班', () {
    final room = ClassroomModel.fromMap({
      'id': 'cls_1',
      'name': '四年级二班',
      'code': 'CS240601',
      'ownerUserId': 'tea_1',
      'memberCount': 12,
      'roleInClass': 'head',
    });
    expect(room.isHead, isTrue);
    expect(room.code, 'CS240601', reason: '班级号必须是 2字母+6数字 的 8 位');
    expect(room.memberCount, 12);

    final asTeacher = ClassroomModel.fromMap(
      room.toMap()..['roleInClass'] = 'teacher',
    );
    expect(asTeacher.isHead, isFalse);
    expect(asTeacher.isTeacherInClass, isTrue);
    final asStudent = ClassroomModel.fromMap(
      room.toMap()..['roleInClass'] = 'student',
    );
    expect(asStudent.isHead, isFalse);
    expect(asStudent.isTeacherInClass, isFalse);
  });

  test('进度行：服务端剪裁后的科目/来源/完成状态必须原样呈现', () {
    final item = ClassProgressItemModel.fromMap({
      'studentId': 'stu_1',
      'studentName': '小林',
      'homeworkId': 'hw_1',
      'title': '今天的数学',
      'subject': '数学',
      'status': 'finished',
      'submittedAt': '2026-12-02T02:00:00.000Z',
      'score': 95,
      'fromClass': true,
    });
    expect(item.studentName, '小林');
    expect(item.subject, '数学');
    expect(item.score, 95);
    expect(item.fromClass, isTrue, reason: '班级作业标记丢了，老师分不清来源');
    expect(item.isFinished, isTrue);
    expect(item.isSubmitted, isTrue);

    final pending = ClassProgressItemModel.fromMap({
      'studentId': 'stu_2',
      'studentName': '小周',
      'homeworkId': 'hw_2',
      'title': '抄写',
      'subject': '语文',
      'status': 'pending',
      'fromClass': false,
    });
    expect(pending.isSubmitted, isFalse);
    expect(pending.fromClass, isFalse);
  });

  test('老师申请动作词与服务端逐字一致', () {
    expect(ClassTeacherDecision.approve.wire, 'approve');
    expect(ClassTeacherDecision.reject.wire, 'reject');
    expect(
      ClassTeacherModel.fromMap({
        'teacherId': 'tea_2',
        'name': '王老师',
        'subject': '语文',
        'status': 'pending',
      }).isPending,
      isTrue,
    );
  });

  test('花名册成员：班级内学号原样解析，空值不拿 studentId 冒充', () {
    final withNo = ClassroomMemberModel.fromMap({
      'studentId': 'stu_1',
      'name': '小林',
      'studentNo': '20260101',
    });
    expect(withNo.studentNo, '20260101');
    final without = ClassroomMemberModel.fromMap({
      'studentId': 'stu_2',
      'name': '小周',
    });
    expect(without.studentNo, '', reason: '缺字段必须显示未设学号，不能把内部 id 当学号给用户看');
  });

  test('花名册底色：男浅蓝、女浅红，未填/其他中性灰，绝不猜性别', () {
    // 2026-12-16 改色前的旧值是男 0xFFE3F4E8（浅绿）、女 0xFFFCE4EC（浅粉）；
    // 硬编码这两条的意义就是「谁把色值改回去，谁在这里红」。
    expect(rosterCellBackground('男'), const Color(0xFFE3EFFB));
    expect(rosterCellBackground('女'), const Color(0xFFFBE7E7));
    expect(rosterCellBackground(''), const Color(0xFFECEEF4));
    expect(rosterCellBackground('其他'), const Color(0xFFECEEF4));
    // 中性灰没跟着动 —— 改色只该改「男 / 女」两档。
    expect(rosterCellBackground('男'), isNot(rosterCellBackground('女')));
    final girl = ClassroomMemberModel.fromMap({
      'studentId': 'stu_3',
      'name': '小陈',
      'gender': '女',
    });
    expect(girl.gender, '女', reason: '服务端只多放行 gender，客户端必须原样解析');
  });

  test('花名册排序：数字学号按数值比，没学号的排最后', () {
    ClassroomMemberModel member(String name, String no) =>
        ClassroomMemberModel(studentId: name, name: name, studentNo: no);
    final sorted = sortRosterByStudentNo([
      member('十号', '10'),
      member('未设', ''),
      member('二号', '2'),
      member('一号', '01'),
    ]);
    expect(sorted.map((x) => x.name), ['一号', '二号', '十号', '未设']);
    // 非数字学号退回字典序，也不能颠倒。
    // 名字刻意与学号顺序相反，防止「漏掉学号比较、只按姓名排」时判据空转。
    final mixed = sortRosterByStudentNo([
      member('甲', '2B'),
      member('乙', '1A'),
    ]);
    expect(mixed.map((x) => x.name), ['乙', '甲']);
  });

  test('花名册竖排：按列切分，学号从上往下填满第一列再到第二列', () {
    ClassroomMemberModel member(int i) => ClassroomMemberModel(
          studentId: 's$i',
          name: '学生$i',
          studentNo: '$i',
        );
    final sorted = List.generate(7, (i) => member(i + 1));
    final cols = rosterColumns(sorted, count: 3);
    // 7 人 3 列 => 每列 3 行：1/2/3 → 4/5/6 → 7。
    expect(
      cols.map((c) => c.map((x) => x.studentNo).toList()).toList(),
      [
        ['1', '2', '3'],
        ['4', '5', '6'],
        ['7'],
      ],
    );
    // 再拼回视觉行：第一行应是 1、4、7（并列跨列），不是 1、2、3 横排。
    final firstRow = [for (final c in cols) c.first.studentNo];
    expect(firstRow, ['1', '4', '7']);
  });

  test('班级公告：作者、内容、时间字段与服务端逐字对应', () {
    final notice = ClassAnnouncementModel.fromMap({
      'id': 'ann_1',
      'classroomId': 'cls_1',
      'authorId': 'tea_1',
      'authorName': '班主任',
      'content': '本周三前交作业',
      'createdAt': '2026-12-02T03:00:00.000Z',
    });
    expect(notice.id, 'ann_1');
    expect(notice.classroomId, 'cls_1');
    expect(notice.authorName, '班主任');
    expect(notice.content, '本周三前交作业');
    expect(notice.createdAt, isNotNull);
  });

  test('公告有效期：过期标记只认服务端，缺字段不能把公告判成过期', () {
    final expired = ClassAnnouncementModel.fromMap({
      'id': 'ann_2',
      'classroomId': 'cls_1',
      'authorId': 'tea_1',
      'authorName': '班主任',
      'content': '上周的作业',
      'createdAt': '2026-11-25T03:00:00.000Z',
      'expiresAt': '2026-12-01T03:00:00.000Z',
      'expired': true,
    });
    expect(expired.expired, isTrue);
    expect(expired.expiresAt, isNotNull);

    // 老服务端（或迁移前的历史行）没有 expired 字段：必须当成**未过期**。
    // 判成 true 会让整块公告从学生端凭空消失，而且哪里都不报错。
    final legacy = ClassAnnouncementModel.fromMap({
      'id': 'ann_3',
      'classroomId': 'cls_1',
      'authorId': 'tea_1',
      'authorName': '班主任',
      'content': '之前的公告',
      'createdAt': '2026-11-20T03:00:00.000Z',
    });
    expect(legacy.expired, isFalse);
    expect(legacy.expiresAt, isNull, reason: '没有期限 = 长期有效');
  });

  test('公告分段：过期的一条进历史，绝不能留在当前列表', () {
    ClassAnnouncementModel make(String id, {bool expired = false}) =>
        ClassAnnouncementModel(
          id: id,
          classroomId: 'cls_1',
          authorId: 'tea_1',
          authorName: '班主任',
          content: id,
          expired: expired,
        );

    final split = ClassroomController.splitAnnouncements([
      make('a1'),
      make('a2', expired: true),
      make('a3'),
    ]);
    expect(split.active.map((x) => x.id), ['a1', 'a3']);
    expect(split.expired.map((x) => x.id), ['a2']);
  });

  test('教师科目分组扁平化后与科目白名单逐字一致', () {
    final flat = kTeacherSubjectGroups
        .expand((group) => group.subjects)
        .toList();
    expect(flat, kSubjectNames, reason: '分组列表漏科/错字会让那一科永远勾不到，且没有任何报错');
  });

  test('完成度过滤：多科里只要一份没完成，该学生全部科目都要列出来', () {
    ClassProgressItemModel row(String student, String subject, String status) =>
        ClassProgressItemModel.fromMap({
          'studentId': student,
          'studentName': student == 'stu_1' ? '小林' : '小周',
          'homeworkId': '$student-$subject',
          'title': '$subject作业',
          'subject': subject,
          'status': status,
        });
    final items = [
      row('stu_1', '数学', 'finished'),
      row('stu_1', '语文', 'pending'),
      row('stu_2', '数学', 'finished'),
      row('stu_2', '语文', 'finished'),
    ];

    final unfinished = groupClassProgress(
      items,
      completion: ClassProgressCompletion.unfinished,
    );
    expect(unfinished.map((g) => g.studentName), ['小林']);
    expect(unfinished.first.items.map((x) => x.subject), [
      '数学',
      '语文',
    ], reason: '只留没完成那一条会让老师误以为小林只欠语文，看不到全貌');
    expect(unfinished.first.allFinished, isFalse);

    final finished = groupClassProgress(
      items,
      completion: ClassProgressCompletion.finished,
    );
    expect(finished.map((g) => g.studentName), ['小周']);
    expect(finished.first.finishedCount, 2);
  });

  test('AI 说要改错题、还没重交：算完成待修改，不能算未完成', () {
    ClassProgressItemModel row(String student, String subject, String status,
            {String? submittedAt, int? score}) =>
        ClassProgressItemModel.fromMap({
          'studentId': student,
          'studentName': student == 'stu_1' ? '小林' : '小周',
          'homeworkId': '$student-$subject-${score ?? 0}',
          'title': '$subject作业',
          'subject': subject,
          'status': status,
          if (submittedAt != null) 'submittedAt': submittedAt,
          if (score != null) 'score': score,
        });
    const t = '2026-12-03T02:00:00.000Z';
    final items = [
      row('stu_1', '数学', 'needFix', submittedAt: t, score: 88),
      row('stu_1', '语文', 'checking', submittedAt: t),
      // 🔴 李雨霏现场：已经批改出分数/错题，但状态字段还停在 pending。
      row('stu_1', '英语', 'pending', submittedAt: t, score: 87),
      row('stu_1', '数学', 'pending', submittedAt: t, score: 85), // 同科去重
      row('stu_2', '语文', 'pending'),
      row('stu_2', '数学', 'timeout'), // 历史没交状态，submitted_at 为空
    ];

    final fix = items[0];
    final stale = items[2];
    expect(fix.isSubmitted, isTrue, reason: 'needFix 有提交时间，学生确实交了');
    expect(fix.isFinished, isFalse, reason: '待更正不是终态');
    expect(fix.isNeedsUpdate, isTrue);
    expect(fix.progressLabel, '完成待修改');
    expect(items[1].progressLabel, '批改中');
    expect(stale.isNeedsUpdate, isTrue, reason: '有批改结果但没落终态，也必须算待修改');
    expect(stale.progressLabel, '完成待修改');
    expect(items[4].progressLabel, '待完成');
    expect(items[5].isSubmitted, isFalse, reason: '历史 timeout 表示没交，不能算已交');

    final group = groupClassProgress(items.take(4).toList()).single;
    expect(group.unfinishedSubjects, isEmpty, reason: '已交待修改绝不能挂「未完成」红牌');
    expect(group.needsUpdateSubjects, ['数学', '语文', '英语']);
    expect(group.needsUpdateSummary, '完成待修改：数学、英语 · 批改中：语文');
    expect(group.completionLabel, '完成待修改：数学、英语 · 批改中：语文');
    expect(group.allFinished, isFalse, reason: '待修改不算「全完成」终态');

    // 全完成的学生，卡片状态只写「完成」。
    final done = groupClassProgress([
      ClassProgressItemModel.fromMap({
        'studentId': 'stu_3',
        'studentName': '小周',
        'homeworkId': 'done_1',
        'title': '数学作业',
        'subject': '数学',
        'status': 'finished',
        'submittedAt': t,
      }),
    ]).single;
    expect(done.completionLabel, '完成');

    // 完成度过滤：只有待修改/checking 的学生，不该出现在「有未完成」里。
    expect(
      groupClassProgress(
        items,
        completion: ClassProgressCompletion.unfinished,
      ).map((g) => g.studentName),
      ['小周'],
      reason: '小林都已交，只是待修改，不能被「有未完成」捞进来',
    );
  });

  test('科目多选：空集是全部科目，指定后只留勾中的科目', () {
    final items = [
      ClassProgressItemModel.fromMap({
        'studentId': 'stu_1',
        'studentName': '小林',
        'homeworkId': 'hw_1',
        'title': '数学',
        'subject': '数学',
        'status': 'finished',
      }),
      ClassProgressItemModel.fromMap({
        'studentId': 'stu_1',
        'studentName': '小林',
        'homeworkId': 'hw_2',
        'title': '语文',
        'subject': '语文',
        'status': 'pending',
      }),
    ];

    final all = groupClassProgress(items);
    expect(all.single.items.length, 2, reason: '空集必须是全部科目，不是空结果');
    final mathOnly = groupClassProgress(items, subjects: {'数学'});
    expect(mathOnly.single.items.map((x) => x.subject), ['数学']);
    expect(mathOnly.single.allFinished, isTrue);
    expect(
      groupClassProgress(
        items,
        subjects: {'数学'},
        completion: ClassProgressCompletion.unfinished,
      ),
      isEmpty,
      reason: '勾中科目后完成度必须按勾中范围判定',
    );
  });

  test('老师登录落到独立首页，不被当成家长', () {
    expect(AuthController.homeRouteFor('student'), '/student-home');
    expect(AuthController.homeRouteFor('teacher'), '/teacher-home');
    expect(AuthController.homeRouteFor('parent'), '/parent-home');
    expect(AuthController.homeRouteFor(null), '/parent-home');
  });

  test('关闭入班认证：服务端回 false 是新值，不是「设置失败」', () async {
    final api = _ApprovalApi()
      ..approvalReply = {
        'requireApproval': false,
        'promoted': 0,
        'classroom': {'id': 'cls_1', 'requireApproval': false},
      };
    final controller = ClassroomController(
      repository: HttpClassroomRepository(api),
    );

    final ok = await controller.setApproval('cls_1', false);

    expect(
      api.lastApprovalBody?['requireApproval'],
      false,
      reason: '请求必须真的发出 false',
    );
    expect(ok, isTrue, reason: '写成功了就不能因为新值是 false 报失败');
    expect(controller.message.value, '已关闭入班认证');
  });

  test('开启入班认证仍正常回显，控制器不把值当成功标记', () async {
    final api = _ApprovalApi()
      ..approvalReply = {
        'requireApproval': true,
        'promoted': 0,
        'classroom': {'id': 'cls_1', 'requireApproval': true},
      };
    final controller = ClassroomController(
      repository: HttpClassroomRepository(api),
    );

    expect(await controller.setApproval('cls_1', true), isTrue);
    expect(controller.message.value, '已开启入班认证');
  });

  test('回显与目标不一致时抛错，不静默把失败当成功', () async {
    final api = _ApprovalApi()
      ..approvalReply = {
        'requireApproval': true,
        'promoted': 0,
        'classroom': {'id': 'cls_1', 'requireApproval': true},
      };
    final repository = HttpClassroomRepository(api);

    await expectLater(
      repository.setApproval('cls_1', false),
      throwsA(isA<DataApiException>()),
    );
  });

  // ===== 一次发布多份作业（迁移 042）=====

  test('发布带 homeworkIds 数组，仍捎上旧字段 homeworkId 给没升级的服务端', () async {
    final api = _BatchShareApi();
    final repository = HttpClassroomRepository(api);

    final result = await repository.publishHomework(
      classroomId: 'cls_1',
      homeworkIds: ['hw_1', 'hw_2', 'hw_3'],
    );
    expect(result.fresh, isTrue);
    expect(result.publishedCount, 3,
      reason: '老服务端不回 itemCount 时按勾选份数兜底');
    expect(api.lastShareBody?['homeworkIds'], ['hw_1', 'hw_2', 'hw_3']);
    expect(
      api.lastShareBody?['homeworkId'],
      'hw_1',
      reason: '老服务端只认 homeworkId，至少要能发出第一份，不能整个请求 400',
    );
  });

  test('接受读 homeworks 全部；老服务端只给 homework 时回退成一项', () async {
    final api = _BatchShareApi()
      ..respondReply = {
        'homeworks': [
          {'id': 'new_1'},
          {'id': 'new_2'},
        ],
        'homework': {'id': 'new_1'},
      };
    expect(
      await HttpClassroomRepository(api).respondToShare(
        receiptId: 'rcp_1',
        action: ClassInboxAction.accepted,
      ),
      ['new_1', 'new_2'],
      reason: '点一次接受要把两份都带回来',
    );

    final oldApi = _BatchShareApi()
      ..respondReply = {'homework': {'id': 'only_1'}};
    expect(
      await HttpClassroomRepository(oldApi).respondToShare(
        receiptId: 'rcp_1',
        action: ClassInboxAction.accepted,
      ),
      ['only_1'],
      reason: '服务端没升级时不能变成「接受了却没作业」',
    );
  });

  test('收件箱一条带多份作业项；老分享没有 homeworkItems 时回退成一项', () {
    final item = ClassInboxItemModel.fromMap({
      'receiptId': 'rcp_1',
      'shareId': 's1',
      'status': 'pending',
      'title': '第一份',
      'subject': '数学',
      'senderName': '小明',
      'homeworkItems': [
        {
          'id': 'it_1',
          'homeworkId': 'hw_1',
          'title': '数学作业',
          'subject': '数学',
        },
        {
          'id': 'it_2',
          'homeworkId': 'hw_2',
          'title': '英语作业',
          'subject': '英语',
        },
      ],
    });
    expect(item.homeworkItems.length, 2);
    expect(item.subjectLabel, '数学、英语');

    final old = ClassInboxItemModel.fromMap({
      'receiptId': 'rcp_2',
      'shareId': 's2',
      'status': 'pending',
      'title': '历史单份',
      'subject': '语文',
    });
    expect(old.homeworkItems.length, 1, reason: '老分享不能变成零份作业');
    expect(old.homeworkItems.single.title, '历史单份');
  });

  test('收件箱每项显示「科目：作业内容」，空科目/空内容也要有兜底', () {
    final item = ClassInboxItemModel.fromMap({
      'receiptId': 'rcp_1',
      'shareId': 's1',
      'status': 'pending',
      'homeworkItems': [
        {
          'id': 'it_1',
          'homeworkId': 'hw_1',
          'title': '写试卷第四大题',
          'subject': '数学',
        },
        {
          'id': 'it_2',
          'homeworkId': 'hw_2',
          'title': '背单词',
          'subject': '英语',
        },
        {
          'id': 'it_3',
          'homeworkId': 'hw_3',
          'title': '没分科的一条',
          'subject': '',
        },
        {
          'id': 'it_4',
          'homeworkId': 'hw_4',
          'title': '',
          'subject': '语文',
        },
      ],
    });
    expect(
      item.homeworkItems.map((x) => x.inboxLabel).toList(),
      ['数学：写试卷第四大题', '英语：背单词', '未分科：没分科的一条', '语文：未命名作业'],
      reason: '每项第一行必须带科目和冒号，不能只显示标题让人猜哪门功课',
    );
  });

  test('控制器一次 publish 带全部勾选，respond 返回全部新作业 id', () async {
    final api = _BatchShareApi()
      ..respondReply = {
        'homeworks': [
          {'id': 'n1'},
          {'id': 'n2'},
        ],
      };
    final controller = ClassroomController(
      repository: HttpClassroomRepository(api),
    );

    expect(
      await controller.publish(
        classroomId: 'cls_1',
        homeworkIds: ['hw_1', 'hw_2'],
      ),
      isTrue,
    );
    expect(api.lastShareBody?['homeworkIds'], ['hw_1', 'hw_2']);

    final ids = await controller.respond('rcp_1', ClassInboxAction.accepted);
    expect(ids, ['n1', 'n2']);
    expect(api.lastRespondBody?['action'], 'accepted');
  });

  // ===== 2026-12-03 静默失败：批里有一份发过 ⇒ 整批被吞、提示还被 loadFor 清掉 =====

  test('发布结果按服务端真实份数显示，不用客户端勾选数冒充', () async {
    final api = _BatchShareApi()
      ..shareReply = {
        'duplicated': false,
        'itemCount': 2,
        'skippedCount': 1,
        'share': {'id': 's_new'},
      };
    final controller = ClassroomController(
      repository: HttpClassroomRepository(api),
    );
    expect(
      await controller.publish(
        classroomId: 'cls_1',
        homeworkIds: ['hw_1', 'hw_2', 'hw_3'],
      ),
      isTrue,
    );
    expect(controller.message.value, '已发布 2 份到班级，1 份之前发过已跳过');
  });

  test('整批都发过时明确提示，且提示不会被 loadFor 清空', () async {
    final api = _BatchShareApi()
      ..shareReply = {
        'duplicated': true,
        'itemCount': 0,
        'skippedCount': 2,
      };
    final controller = ClassroomController(
      repository: HttpClassroomRepository(api),
    );
    expect(
      await controller.publish(
        classroomId: 'cls_1',
        homeworkIds: ['hw_1', 'hw_2'],
      ),
      isFalse,
    );
    expect(controller.message.value, '这些作业之前都发过了');
  });

  test('发件箱带出整批作业项，发布弹窗才知道哪些已发过', () {
    final share = ClassHomeworkShareModel.fromMap({
      'id': 's_1',
      'classroomId': 'cls_1',
      'senderId': 'stu_1',
      'senderName': '小明',
      'homeworkId': 'hw_1',
      'title': '第一份',
      'subject': '数学',
      'summary': '',
      'homeworkItems': [
        {'id': 'it_1', 'homeworkId': 'hw_1', 'title': '第一份'},
        {'id': 'it_2', 'homeworkId': 'hw_2', 'title': '第二份'},
      ],
    });
    expect(share.homeworkItems.map((x) => x.homeworkId), ['hw_1', 'hw_2']);

    final legacy = ClassHomeworkShareModel.fromMap({
      'id': 's_2',
      'homeworkId': 'hw_old',
      'title': '历史单份',
    });
    expect(legacy.homeworkItems, isEmpty,
      reason: '老分享缺字段时为空，调用方按 homeworkId 自己回退');
  });
}

/// 只模拟入班认证写接口和两个列表读接口；其余路径走不到，走到就炸。
class _ApprovalApi extends DataApiClient {
  _ApprovalApi()
    : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  Map<String, dynamic> approvalReply = const <String, dynamic>{};
  Map<String, Object?>? lastApprovalBody;

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async {
    if (path == '/data/classroom') {
      return {
        'items': [
          <String, dynamic>{
            'id': 'cls_1',
            'name': '四年级二班',
            'code': 'CS240601',
            'ownerUserId': 'tea_1',
            'memberCount': 3,
            'roleInClass': 'head',
            'requireApproval': false,
          },
        ],
      };
    }
    if (path == '/data/classroom/students/pending') {
      return {'items': <dynamic>[]};
    }
    throw UnimplementedError('这条判据不该访问 $path');
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    Object? body,
    String? authToken,
    Duration? timeout,
  }) async {
    if (path == '/data/classroom/approval') {
      lastApprovalBody = Map<String, Object?>.from(body as Map);
      return approvalReply;
    }
    throw UnimplementedError('这条判据不该访问 $path');
  }
}

/// 只模拟批量发布/接受与 loadFor 的三个读接口；其余路径走到就炸。
class _BatchShareApi extends DataApiClient {
  _BatchShareApi()
    : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  Map<String, Object?>? lastShareBody;
  Map<String, Object?>? lastRespondBody;
  Map<String, dynamic> respondReply = const <String, dynamic>{};
  Map<String, dynamic> shareReply = const <String, dynamic>{
    'duplicated': false,
    'share': {'id': 's_new'},
  };

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async {
    if (path == '/data/classroom'
        || path == '/data/classroom/inbox'
        || path == '/data/classroom/share/sent') {
      return {'items': <dynamic>[]};
    }
    throw UnimplementedError('这条判据不该访问 $path');
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    Object? body,
    String? authToken,
    Duration? timeout,
  }) async {
    if (path == '/data/classroom/share') {
      lastShareBody = Map<String, Object?>.from(body as Map);
      return shareReply;
    }
    if (path == '/data/classroom/inbox/respond') {
      lastRespondBody = Map<String, Object?>.from(body as Map);
      return respondReply;
    }
    throw UnimplementedError('这条判据不该访问 $path');
  }
}
