import '../models/classroom_model.dart';
import '../models/homework_model.dart';
import 'data_api_client.dart';
import 'data_row_values.dart';

/// 班级功能的服务端实现。
///
/// 刻意**不做本地实现**：班级的本质是"另一个人的作业"，单机 SQLite 里没有第二个人。
/// 本地模式下页面会如实提示"班级需要联网"，而不是假装本地也能用（那是假的）。
///
/// 所有身份都由 token 推导：这里没有 `studentId` / `teacherId` 参数 —— 服务端
/// 认 `ctx.userId`，客户端传什么都进不了库（迁移规则 R1）。
class HttpClassroomRepository {
  HttpClassroomRepository(this._api);

  final DataApiClient _api;

  Future<List<ClassroomModel>> listClassrooms() async {
    final items = await _api.getItems('/data/classroom');
    return items.map(ClassroomModel.fromMap).toList();
  }

  /// 建班，返回**服务端存下来的那一行**。
  /// 班级号 = 学校简称(2字母) + 班号(6数字)，由服务端拼接、查重并大写归一。
  Future<ClassroomModel> createClassroom(
    String name, {
    required String schoolCode,
    required String classNo,
  }) async {
    final data = await _api.postJson(
      '/data/classroom',
      body: {'name': name, 'schoolCode': schoolCode, 'classNo': classNo},
    );
    final row = data['classroom'];
    if (row is! Map) {
      throw DataApiException(code: 'bad_response', message: '建班未返回班级信息');
    }
    return ClassroomModel.fromMap(Map<String, dynamic>.from(row));
  }

  /// 凭班级号申请加入。班主任可能开了认证，所以要看 `status` 才知道是否真进了班。
  Future<ClassJoinResult> requestJoin(String code) async {
    final data = await _api.postJson(
      '/data/classroom/apply',
      body: {'code': code},
    );
    return ClassJoinResult.fromMap(data);
  }

  /// 兼容旧调用方：`joined` 只表示这次是否新建了申请行，待审时也可能为 true。
  /// 新代码请用 [requestJoin] 看 `inClass` / `pending`。
  Future<bool> applyToClassroom(String code) async =>
      (await requestJoin(code)).joined;

  Future<List<ClassroomMemberModel>> listMembers(String classroomId) async {
    final items = await _api.getItems(
      '/data/classroom/members',
      query: {'classroomId': classroomId},
    );
    return items.map(ClassroomMemberModel.fromMap).toList();
  }

  /// 把一份作业发布到班级。返回是否真的新发了一条（重复发布返回 false）。
  /// 一次发布多份作业（默认全选由页面负责）。
  ///
  /// 两个字段都发：`homeworkIds` 是新的批量口径，`homeworkId` 留给还没升级的
  /// 服务端 —— 它只认第一份，但至少不会把整个发布请求打回 400。
  Future<ClassPublishResult> publishHomework({
    required String classroomId,
    required List<String> homeworkIds,
  }) async {
    final data = await _api.postJson(
      '/data/classroom/share',
      body: {
        'classroomId': classroomId,
        'homeworkIds': homeworkIds,
        'homeworkId': homeworkIds.isEmpty ? '' : homeworkIds.first,
      },
    );
    return ClassPublishResult.fromMap(
      data,
      requestedCount: homeworkIds.length,
    );
  }

  Future<List<ClassInboxItemModel>> listInbox({
    String status = 'pending',
  }) async {
    final items = await _api.getItems(
      '/data/classroom/inbox',
      query: {'status': status},
    );
    return items.map(ClassInboxItemModel.fromMap).toList();
  }

  Future<List<ClassHomeworkShareModel>> listSentShares() async {
    final items = await _api.getItems('/data/classroom/share/sent');
    return items.map(ClassHomeworkShareModel.fromMap).toList();
  }

  /// 接受或忽略。返回接受时新建的**全部**作业 id（忽略时空列表）。
  ///
  /// 页面随后整表重拉，而不是把这条结果塞回内存 —— 收件箱要移出 pending，
  /// 作业 tab 要新增几行，两处都由"重拉"统一解决，不需要两份真相。
  Future<List<String>> respondToShare({
    required String receiptId,
    required ClassInboxAction action,
  }) async {
    final data = await _api.postJson(
      '/data/classroom/inbox/respond',
      body: {'receiptId': receiptId, 'action': action.wire},
    );
    // 新服务端给 homeworks（全部），老服务端只给 homework（第一份）——
    // 两者都认，空窗期不会因为读不到数组就"接受了但没作业"。
    final raw = data['homeworks'];
    if (raw is List && raw.isNotEmpty) {
      return raw
          .whereType<Map>()
          .map((x) => textOf(Map<String, dynamic>.from(x)['id']))
          .where((id) => id.isNotEmpty)
          .toList();
    }
    final homework = data['homework'];
    if (homework is! Map) return const [];
    final id = textOf(homework['id']);
    return id.isEmpty ? const [] : [id];
  }

  // ===== 任课老师（迁移 037）=====

  /// 老师凭班级号申请，返回是否真的新申请了（重复/已通过为 false）。
  Future<bool> applyTeacher(String code) async {
    final data = await _api.postJson(
      '/data/classroom/teacher/apply',
      body: {'code': code},
    );
    return boolOf(data['applied']);
  }

  Future<List<ClassTeacherModel>> listTeachers(
    String classroomId, {
    String status = 'active',
  }) async {
    final items = await _api.getItems(
      '/data/classroom/teacher',
      query: {'classroomId': classroomId, 'status': status},
    );
    return items.map(ClassTeacherModel.fromMap).toList();
  }

  /// 班主任确认/拒绝老师申请。返回服务端定下来的状态。
  Future<String> decideTeacher(
    String classroomId,
    String teacherId,
    ClassTeacherDecision action,
  ) async {
    final data = await _api.postJson(
      '/data/classroom/teacher/decide',
      body: {
        'classroomId': classroomId,
        'teacherId': teacherId,
        'action': action.wire,
      },
    );
    final teacher = data['teacher'];
    if (teacher is! Map) return '';
    return textOf(teacher['status']);
  }

  /// 转让班主任。返回更新后的班级（owner 由服务端给）。
  Future<ClassroomModel> transferHead(
    String classroomId,
    String teacherId,
  ) async {
    final data = await _api.postJson(
      '/data/classroom/teacher/transfer',
      body: {'classroomId': classroomId, 'teacherId': teacherId},
    );
    final room = data['classroom'];
    if (room is! Map) {
      throw DataApiException(code: 'bad_response', message: '转让未返回班级信息');
    }
    return ClassroomModel.fromMap(Map<String, dynamic>.from(room));
  }

  /// 指定班级当天作业完成情况。科目过滤只在服务端做，这里不传 subject。
  Future<ClassProgressResult> progress(
    String classroomId, {
    String? date,
  }) async {
    final data = await _api.getJson(
      '/data/classroom/progress',
      query: {
        'classroomId': classroomId,
        if (date != null && date.isNotEmpty) 'date': date,
      },
    );
    final items = (data['items'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (x) => ClassProgressItemModel.fromMap(Map<String, dynamic>.from(x)),
        )
        .toList();
    return ClassProgressResult(
      items: items,
      day: textOf(data['day']),
      isHead: boolOf(data['isHead']),
      scopeSubject: textOf(data['scopeSubject']),
    );
  }

  /// 本班公告：学生和任课老师只读，班主任多一个发布入口。
  ///
  /// [includeExpired] 为 true 时连**已过期**的一起取 —— 页面上要分成
  /// 「当前公告」和「历史公告」两段，分两次请求会让两段的时间基准不一致
  /// （中间刚过期一条，就会同时出现在/不出现在两边）。
  Future<List<ClassAnnouncementModel>> listAnnouncements(
    String classroomId, {
    bool includeExpired = false,
  }) async {
    final items = await _api.getItems(
      '/data/classroom/announcement',
      query: {
        'classroomId': classroomId,
        if (includeExpired) 'includeExpired': '1',
      },
    );
    return items.map(ClassAnnouncementModel.fromMap).toList();
  }

  Future<ClassAnnouncementModel> publishAnnouncement(
    String classroomId,
    String content, {
    int expiresInDays = 7,
  }) async {
    final data = await _api.postJson(
      '/data/classroom/announcement',
      body: {
        'classroomId': classroomId,
        'content': content,
        // 传天数而不是绝对时间：有效期按服务端时钟算，手机时间不准也不会跑偏。
        'expiresInDays': expiresInDays,
      },
    );
    final row = data['announcement'];
    if (row is! Map) {
      throw DataApiException(code: 'bad_response', message: '发布公告未返回公告内容');
    }
    return ClassAnnouncementModel.fromMap(Map<String, dynamic>.from(row));
  }

  Future<bool> retractAnnouncement(String id) async {
    final data = await _api.postJson(
      '/data/classroom/announcement/retract',
      body: {'id': id},
    );
    return boolOf(data['deleted']);
  }

  /// 班主任维护班级内学号。空串表示清除。
  Future<void> setStudentNo(
    String classroomId,
    String studentId,
    String studentNo,
  ) async {
    await _api.postJson(
      '/data/classroom/member/student-no',
      body: {
        'classroomId': classroomId,
        // 不能叫 studentId：框架会把老师请求收窄到空 visibleStudents 而 403。
        'memberId': studentId,
        'studentNo': studentNo,
      },
    );
  }

  // ===== 入班认证（迁移 040）=====

  /// 班主任开关「加入班级是否需要认证」。关闭时服务端会把 pending 一并转 active。
  ///
  /// ⚠️ 返回体里的 `requireApproval` 是**写入后的新值**，不是「成功标记」。
  /// 关掉认证时它本来就是 `false`；早先把它当 bool 成功标记返回，结果
  /// 「设置成功、界面开关也变了、却弹设置失败」，再点一次打开才变绿。
  /// 这里改成：成功 = 接口没抛错，且回显与目标一致；不一致才算异常。
  Future<void> setApproval(String classroomId, bool requireApproval) async {
    final data = await _api.postJson(
      '/data/classroom/approval',
      body: {'classroomId': classroomId, 'requireApproval': requireApproval},
    );
    final row = data['classroom'];
    final echo = row is Map
        ? Map<String, dynamic>.from(row)['requireApproval']
        : data['requireApproval'];
    if (echo is! bool || echo != requireApproval) {
      throw DataApiException(
        code: 'bad_response',
        message: '入班认证设置后回显不一致，请刷新班级页确认',
      );
    }
  }

  Future<List<ClassPendingStudentModel>> listPendingStudents(
    String classroomId,
  ) async {
    final items = await _api.getItems(
      '/data/classroom/students/pending',
      query: {'classroomId': classroomId},
    );
    return items.map(ClassPendingStudentModel.fromMap).toList();
  }

  /// 复用老师的审批词表：approve / reject 两个值两边逐字一致。
  Future<String> decideStudent(
    String classroomId,
    ClassTeacherDecision action, {
    required String memberId,
  }) async {
    final data = await _api.postJson(
      '/data/classroom/student/decide',
      body: {
        'classroomId': classroomId,
        // 不能叫 studentId：框架会把老师请求收窄到空 visibleStudents 而 403。
        'memberId': memberId,
        'decision': action.wire,
      },
    );
    return textOf(data['status']);
  }
}

/// 与服务端 `CLASSROOM_TEACHER_DECISIONS` 的键逐字对应。
enum ClassTeacherDecision {
  approve('approve'),
  reject('reject');

  const ClassTeacherDecision(this.wire);
  final String wire;
}

/// 与服务端 `CLASS_HOMEWORK_RECEIPT_DECIDED` 逐字对应。
enum ClassInboxAction {
  accepted('accepted'),
  ignored('ignored');

  const ClassInboxAction(this.wire);
  final String wire;
}

/// 发布用的作业来源：只从当天作业里挑，字段与 [HomeworkItem] 对齐。
class ClassPublishCandidate {
  const ClassPublishCandidate({
    required this.id,
    required this.title,
    required this.subject,
    this.dueAt,
  });

  factory ClassPublishCandidate.fromHomework(HomeworkItem item) =>
      ClassPublishCandidate(
        id: item.id,
        title: item.title,
        subject: item.subject,
        dueAt: item.dueAt,
      );

  final String id;
  final String title;
  final String subject;
  final DateTime? dueAt;
}
