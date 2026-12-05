import '../services/data_row_values.dart';

/// 班级（迁移 036，037 增强）。
///
/// `code` 是 8 位班级号：2 位学校简称 + 6 位班号，由班主任建班时给出。
/// `roleInClass` 取 head / teacher / student —— 表达**我与这个班的关系**，
/// 不是账号的全局角色。班主任 = `classroom.owner_user_id`，只有一个真相；
/// 转让后原班主任变成 teacher，不再是 head。
class ClassroomModel {
  const ClassroomModel({
    required this.id,
    required this.name,
    required this.code,
    required this.ownerUserId,
    required this.memberCount,
    required this.roleInClass,
    this.createdAt,
    this.requireApproval = false,
  });

  factory ClassroomModel.fromMap(Map<String, dynamic> row) => ClassroomModel(
    id: textOf(row['id']),
    name: textOf(row['name'], fallback: '未命名班级'),
    code: textOf(row['code']),
    ownerUserId: textOf(row['ownerUserId']),
    memberCount: intOf(row['memberCount']),
    roleInClass: textOf(row['roleInClass'], fallback: 'student'),
    createdAt: timeOf(row['createdAt']),
    requireApproval: boolOf(row['requireApproval']),
  );

  final String id;
  final String name;
  final String code;
  final String ownerUserId;
  final int memberCount;
  final String roleInClass;
  final DateTime? createdAt;

  /// 入班是否需要班主任确认（迁移 040）。默认 false，老班仍是申请即加入。
  final bool requireApproval;

  /// 班主任：`classroom.owner_user_id = 我`。不能靠 `ownerUserId == 当前用户`
  /// 在客户端现算 —— 转让之后本地缓存里的 ownerUserId 可能还是旧的。
  bool get isHead => roleInClass == 'head';

  bool get isTeacherInClass => roleInClass == 'teacher';

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'code': code,
    'ownerUserId': ownerUserId,
    'memberCount': memberCount,
    'roleInClass': roleInClass,
    'createdAt': createdAt?.toIso8601String(),
    'requireApproval': requireApproval,
  };
}

/// 学生申请入班的结果。
///
/// `joined` 是「这次是否新建了申请行」；`inClass` 才是「我现在在不在班里」。
/// 班主任开了认证时两者会分叉：申请行建成功（joined=true），但人还没进班。
class ClassJoinResult {
  const ClassJoinResult({
    required this.joined,
    required this.inClass,
    required this.pending,
    required this.status,
    this.classroom,
  });

  factory ClassJoinResult.fromMap(Map<String, dynamic> row) => ClassJoinResult(
    joined: boolOf(row['joined']),
    inClass: boolOf(row['inClass']),
    pending: boolOf(row['pending']),
    status: textOf(row['status']),
    classroom: row['classroom'] is Map
        ? ClassroomModel.fromMap(
            Map<String, dynamic>.from(row['classroom'] as Map),
          )
        : null,
  );

  final bool joined;
  final bool inClass;
  final bool pending;
  final String status;
  final ClassroomModel? classroom;
}

/// 待班主任确认的入班申请。老师读不到学生整行，姓名只从受控函数拿。
class ClassPendingStudentModel {
  const ClassPendingStudentModel({
    required this.memberId,
    required this.studentId,
    required this.name,
    this.requestedAt,
  });

  factory ClassPendingStudentModel.fromMap(Map<String, dynamic> row) =>
      ClassPendingStudentModel(
        memberId: textOf(row['memberId']),
        studentId: textOf(row['studentId']),
        name: textOf(row['name'], fallback: '同学'),
        requestedAt: timeOf(row['requestedAt']),
      );

  /// 审批接口认成员行 id，不认 studentId（后者会被框架的可见性校验挡掉）。
  final String memberId;
  final String studentId;
  final String name;
  final DateTime? requestedAt;
}

/// 班级成员。名字由服务端 `classroom_peer_names()` 只取 id + name + student_no
/// + gender 返回（不暴露手机号）；gender 只给花名册单元格上底色。
class ClassroomMemberModel {
  const ClassroomMemberModel({
    required this.studentId,
    required this.name,
    this.studentNo = '',
    this.gender = '',
  });

  factory ClassroomMemberModel.fromMap(Map<String, dynamic> row) =>
      ClassroomMemberModel(
        studentId: textOf(row['studentId']),
        name: textOf(row['name'], fallback: '同学'),
        // 班级内学号，默认空；不要拿 studentId 冒充学号显示给用户。
        studentNo: textOf(row['studentNo']),
        // 个人页规范词是 男/女/其他/未填写；空值走中性底色，不猜性别。
        gender: textOf(row['gender']),
      );

  final String studentId;
  final String name;
  final String studentNo;
  final String gender;
}

/// 一条班级作业分享的**文字快照**。照片不复制（已与用户确认的口径）。
/// 一次班级分享里的单个作业项（迁移 042）。
///
/// 历史分享没有 item 行，服务端会用 share 自身那一份回退成一项 ——
/// 所以客户端永远按「一个分享 N 个作业项」处理，不需要为老数据写分支。
class ClassHomeworkShareItemModel {
  const ClassHomeworkShareItemModel({
    required this.id,
    required this.homeworkId,
    required this.title,
    required this.subject,
    this.dueAt,
    this.estimatedMinutes,
    this.summary = '',
  });

  factory ClassHomeworkShareItemModel.fromMap(Map<String, dynamic> row) =>
      ClassHomeworkShareItemModel(
        id: textOf(row['id']),
        homeworkId: textOf(row['homeworkId']),
        title: textOf(row['title'], fallback: '班级作业'),
        subject: textOf(row['subject']),
        dueAt: timeOf(row['dueAt']),
        estimatedMinutes: intOrNull(row['estimatedMinutes']),
        summary: textOf(row['summary']),
      );

  final String id;
  final String homeworkId;
  final String title;
  final String subject;
  final DateTime? dueAt;
  final int? estimatedMinutes;
  final String summary;

  /// 收件箱里每一份作业的显示行：**科目：作业内容**。
  ///
  /// 学生反馈「只看标题分不清是哪门功课」——科目必须写在每项最前面，
  /// 一处定义、单项多项共用，避免两处格式慢慢漂开（2026-12-03）。
  String get inboxLabel {
    final subjectText = subject.trim().isEmpty ? '未分科' : subject.trim();
    final titleText = title.trim().isEmpty ? '未命名作业' : title.trim();
    return '$subjectText：$titleText';
  }
}

class ClassHomeworkShareModel {
  const ClassHomeworkShareModel({
    required this.id,
    required this.classroomId,
    required this.senderId,
    required this.senderName,
    required this.homeworkId,
    required this.title,
    required this.subject,
    required this.summary,
    this.dueAt,
    this.estimatedMinutes,
    this.createdAt,
    this.classroomName = '',
    List<ClassHomeworkShareItemModel>? homeworkItems,
  }) : homeworkItems = homeworkItems ?? const [];

  factory ClassHomeworkShareModel.fromMap(Map<String, dynamic> row) =>
      ClassHomeworkShareModel(
        id: textOf(row['id']),
        classroomId: textOf(row['classroomId']),
        senderId: textOf(row['senderId']),
        senderName: textOf(row['senderName'], fallback: '同学'),
        homeworkId: textOf(row['homeworkId']),
        title: textOf(row['title'], fallback: '班级作业'),
        subject: textOf(row['subject']),
        summary: textOf(row['summary']),
        dueAt: timeOf(row['dueAt']),
        estimatedMinutes: intOrNull(row['estimatedMinutes']),
        createdAt: timeOf(row['createdAt']),
        classroomName: textOf(row['classroomName']),
        homeworkItems: row['homeworkItems'] is List
            ? (row['homeworkItems'] as List)
                .whereType<Map>()
                .map(
                  (x) => ClassHomeworkShareItemModel.fromMap(
                    Map<String, dynamic>.from(x),
                  ),
                )
                .toList()
            : null,
      );

  final String id;
  final String classroomId;
  final String senderId;
  final String senderName;
  final String homeworkId;
  final String title;
  final String subject;
  final String summary;
  final DateTime? dueAt;
  final int? estimatedMinutes;
  final DateTime? createdAt;
  final String classroomName;

  /// 这一批分享里的全部作业项。老服务端/历史分享缺字段时为空，
  /// 调用方要自行回退到 `homeworkId` 那一份，不能当成"这份分享没有作业"。
  final List<ClassHomeworkShareItemModel> homeworkItems;
}

/// 一次批量发布的真实结果。
///
/// 服务端会跳过"这批里已经发过的那几份"，所以**不能拿客户端勾选的份数**
/// 当成功份数（2026-12-03 的静默失败就是这么来的）。老服务端不回
/// `itemCount` / `skippedCount` 时按勾选份数兜底，保持升级期行为不变。
class ClassPublishResult {
  const ClassPublishResult({
    required this.fresh,
    required this.publishedCount,
    required this.skippedCount,
  });

  factory ClassPublishResult.fromMap(
    Map<String, dynamic> row, {
    required int requestedCount,
  }) {
    final duplicated = boolOf(row['duplicated']);
    final rawCount = row['itemCount'];
    final publishedCount = rawCount is num
        ? rawCount.toInt()
        : (duplicated ? 0 : requestedCount);
    final rawSkipped = row['skippedCount'];
    final skippedCount = rawSkipped is num
        ? rawSkipped.toInt()
        : (duplicated ? requestedCount : 0);
    return ClassPublishResult(
      fresh: publishedCount > 0,
      publishedCount: publishedCount,
      skippedCount: skippedCount,
    );
  }

  /// 这次是否真的发出了新分享。
  final bool fresh;
  final int publishedCount;
  final int skippedCount;
}

/// 我收到的一条班级作业。
///
/// 状态词与服务端 `vocab.js` 逐字一致：pending / accepted / ignored。
/// `pending` 才需要按钮；已处理的两态只用于查看历史。
class ClassInboxItemModel {
  const ClassInboxItemModel({
    required this.receiptId,
    required this.shareId,
    required this.status,
    required this.share,
    this.decidedAt,
    this.acceptedHomeworkId = '',
    List<ClassHomeworkShareItemModel>? homeworkItems,
  }) : homeworkItems = homeworkItems ?? const [];

  factory ClassInboxItemModel.fromMap(Map<String, dynamic> row) {
    // 收件箱那一行 join 出来的是 `share_id`，分享模型读的键是 `id`。
    // 在这里补上，而不是给分享模型加一个"有时候叫 id 有时候叫 shareId"的分支。
    final shareRow = Map<String, dynamic>.from(row)
      ..['id'] = textOf(row['shareId']);
    final share = ClassHomeworkShareModel.fromMap(shareRow);
    final rawItems = row['homeworkItems'];
    // 服务端还没升级时不返 homeworkItems —— 按 share 自身回退成一项，
    // 否则整条收件箱在升级空窗期会变成"分享里零份作业"，点了没反应。
    final items = rawItems is List && rawItems.isNotEmpty
        ? rawItems
            .whereType<Map>()
            .map((x) => ClassHomeworkShareItemModel.fromMap(Map<String, dynamic>.from(x)))
            .toList()
        : [
            ClassHomeworkShareItemModel(
              id: share.id,
              homeworkId: share.homeworkId,
              title: share.title,
              subject: share.subject,
              dueAt: share.dueAt,
              estimatedMinutes: share.estimatedMinutes,
              summary: share.summary,
            ),
          ];
    return ClassInboxItemModel(
      receiptId: textOf(row['receiptId']),
      shareId: textOf(row['shareId']),
      status: textOf(row['status'], fallback: 'pending'),
      share: share,
      decidedAt: timeOf(row['decidedAt']),
      acceptedHomeworkId: textOf(row['acceptedHomeworkId']),
      homeworkItems: items,
    );
  }

  final String receiptId;
  final String shareId;
  final String status;
  final ClassHomeworkShareModel share;
  final DateTime? decidedAt;
  final String acceptedHomeworkId;
  final List<ClassHomeworkShareItemModel> homeworkItems;

  bool get isPending => status == 'pending';
  bool get isAccepted => status == 'accepted';

  /// 一次发布可能跨科目；去重后拼成标签，空科目不占位。
  String get subjectLabel {
    final labels = homeworkItems
        .map((x) => x.subject)
        .where((x) => x.isNotEmpty)
        .toSet()
        .join('、');
    return labels.isEmpty ? '未分科' : labels;
  }

  Map<String, dynamic> toMap() => {
    'receiptId': receiptId,
    'shareId': shareId,
    'status': status,
    'acceptedHomeworkId': acceptedHomeworkId,
  };
}

/// 班级里的老师（迁移 037）。名字与科目来自受控函数，不含手机号。
class ClassTeacherModel {
  const ClassTeacherModel({
    required this.teacherId,
    required this.name,
    required this.subject,
    required this.status,
  });

  factory ClassTeacherModel.fromMap(Map<String, dynamic> row) =>
      ClassTeacherModel(
        teacherId: textOf(row['teacherId']),
        name: textOf(row['name'], fallback: '未命名老师'),
        subject: textOf(row['subject'], fallback: '未分科'),
        status: textOf(row['status'], fallback: 'active'),
      );

  final String teacherId;
  final String name;
  final String subject;
  final String status;

  bool get isPending => status == 'pending';
}

/// 老师看到的一条作业完成情况（迁移 037）。
///
/// 服务端已按 ①本班 ②当天（Asia/Shanghai，按 dueAt） ③本科目（班主任除外）
/// 剪过；「作业检查」页可以再按 subject 做**显示层**筛选，但不能改变服务端
/// 已有的剪裁范围（任课老师本来就只能看本科目，筛不出别的东西）。
class ClassProgressItemModel {
  const ClassProgressItemModel({
    required this.studentId,
    required this.studentName,
    required this.homeworkId,
    required this.title,
    required this.subject,
    required this.status,
    this.dueAt,
    this.submittedAt,
    this.score,
    this.fromClass = false,
  });

  factory ClassProgressItemModel.fromMap(Map<String, dynamic> row) =>
      ClassProgressItemModel(
        studentId: textOf(row['studentId']),
        studentName: textOf(row['studentName'], fallback: '同学'),
        homeworkId: textOf(row['homeworkId']),
        title: textOf(row['title'], fallback: '未命名作业'),
        subject: textOf(row['subject'], fallback: '未分科'),
        status: textOf(row['status'], fallback: 'pending'),
        dueAt: timeOf(row['dueAt']),
        submittedAt: timeOf(row['submittedAt']),
        score: intOrNull(row['score']),
        fromClass: boolOf(row['fromClass']),
      );

  final String studentId;
  final String studentName;
  final String homeworkId;
  final String title;
  final String subject;
  final String status;
  final DateTime? dueAt;
  final DateTime? submittedAt;
  final int? score;
  final bool fromClass;

  /// 与 `HomeworkStatus` 同一套词：`finished` 才是终态。
  bool get isFinished => status == 'finished';

  /// 学生是否已经把作业交上来。
  ///
  /// ⚠️ 用归一后的状态词判断，不能直接 `status != 'pending'`：
  /// 历史 `timeout` 也表示"没交"，直接比会把 12 条没提交的旧作业算成已交
  /// （2026-12-03 本机核对：timeout 行 submitted_at 全为空）。
  bool get isSubmitted =>
      submittedAt != null || status == 'checking'
      || status == 'needFix' || status == 'finished';

  /// 已交但还要动一下：AI 批改中 / 判出错题要求学生更正。
  ///
  /// 🔴 2026-12-03 李雨霏现场：数学作业 `status=pending`，但 submitted_at 与
  /// score=87 / wrong_count=1 都已在——AI 判出错题后状态字段没落到 needFix。
  /// 所以「有批改结果且不是终态」也必须归到待更新，否则分组状态栏会空白。
  bool get isNeedsUpdate =>
      status == 'checking'
      || status == 'needFix'
      || (submittedAt != null && score != null && !isFinished);

  /// 老师端作业统计的状态文案。一处定义，卡片/明细共用，避免两处漂移。
  /// needFix 与「已批改但没落终态」都按用户口径写「完成待修改」。
  String get progressLabel {
    if (isFinished) return '已完成';
    if (status == 'checking') return '批改中';
    if (isNeedsUpdate) return '完成待修改';
    return '待完成';
  }
}

/// 一次进度查询的结果与剪裁口径。
///
/// [scopeSubject] 为空 = 班主任看全科；非空 = 任课老师只看这一科。
/// 客户端不拿它再过滤一次列表（服务端已经剪过，重复过滤会把班主任也压成一科）。
class ClassProgressResult {
  const ClassProgressResult({
    required this.items,
    required this.day,
    required this.isHead,
    required this.scopeSubject,
  });

  final List<ClassProgressItemModel> items;
  final String day;
  final bool isHead;
  final String scopeSubject;
}

/// 班级公告（迁移 038，有效期见迁移 041）。班主任发布，本班学生和任课老师可读。
///
/// 只有作者能撤回：服务端 DELETE policy 认 author_id，页面上的删除按钮
/// 只是把这件事说出来，不是权限来源。
class ClassAnnouncementModel {
  const ClassAnnouncementModel({
    required this.id,
    required this.classroomId,
    required this.authorId,
    required this.authorName,
    required this.content,
    this.createdAt,
    this.expiresAt,
    this.expired = false,
  });

  factory ClassAnnouncementModel.fromMap(Map<String, dynamic> row) =>
      ClassAnnouncementModel(
        id: textOf(row['id']),
        classroomId: textOf(row['classroomId']),
        authorId: textOf(row['authorId']),
        authorName: textOf(row['authorName'], fallback: '老师'),
        content: textOf(row['content']),
        createdAt: timeOf(row['createdAt']),
        expiresAt: timeOf(row['expiresAt']),
        // 过期与否**只认服务端算的**：手机时钟不准时，客户端自己比时间会
        // 出现「标着已过期却还在公共区」这种自相矛盾的画面。
        expired: row['expired'] == true,
      );

  final String id;
  final String classroomId;
  final String authorId;
  final String authorName;
  final String content;
  final DateTime? createdAt;

  /// 有效期截止。`null` = 长期有效（只有迁移前的历史公告会这样）。
  final DateTime? expiresAt;

  /// 服务端判定的「已过期」。默认 false，缺字段时不会把公告误判成过期。
  final bool expired;
}

/// 作业检查页按学生聚合后的一行。
///
/// 服务端返回的是「一个学生 × 一份作业」一行；老师看完成情况时要按学生看，
/// 否则「小林三科里有两科做完」会被拆成两条，无法回答「这个孩子做完了吗」。
class ClassProgressGroup {
  const ClassProgressGroup({
    required this.studentId,
    required this.studentName,
    required this.items,
  });

  final String studentId;
  final String studentName;
  final List<ClassProgressItemModel> items;

  int get finishedCount => items.where((x) => x.isFinished).length;

  /// 真正**没交**的科目，去重且保持原顺序。
  ///
  /// 🔴 2026-12-03：原来用 `!isFinished`，把"已交、AI 判错题要改、还没重交"
  /// 的 `needFix` 也算成没做——本机 26 条 needFix 全有提交时间，学生确实交了。
  /// 未完成只回答一件事「哪几科还没交上来」，待更正另列 [needsUpdateSubjects]。
  /// 同一科可能有多份作业（个人 + 班级），只列一次科目名，不重复堆科名。
  List<String> get unfinishedSubjects {
    final seen = <String>{};
    return [
      for (final item in items)
        if (!item.isSubmitted && seen.add(item.subject)) item.subject,
    ];
  }

  /// 已交但还要动一下的科目（批改中 / 待更正），去重且保持原顺序。
  /// 状态文案取 [ClassProgressItemModel.progressLabel] 那一套词。
  List<String> get needsUpdateSubjects {
    final seen = <String>{};
    return [
      for (final item in items)
        if (item.isNeedsUpdate && seen.add(item.subject)) item.subject,
    ];
  }

  /// 是否有真没交的作业。
  bool get hasUnfinished => items.any((x) => !x.isSubmitted);

  /// 已交待更新的汇总文案，按状态词分组（复用 [ClassProgressItemModel.progressLabel]，
  /// 不另造"待处理"这种第二套词）。例：`完成待修改：数学 · 批改中：英语`。
  /// 同一科有多份时只列一次，避免「数学、数学」。
  String get needsUpdateSummary {
    final byLabel = <String, Set<String>>{};
    for (final item in items) {
      if (item.isNeedsUpdate) {
        byLabel.putIfAbsent(item.progressLabel, () => <String>{}).add(item.subject);
      }
    }
    return byLabel.entries
        .map((e) => '${e.key}：${e.value.join('、')}')
        .join(' · ');
  }

  /// 完成情况卡片一处定义的分组状态文案：
  /// 全完成→「完成」；真没交→「未完成：X」；已交待更新→按状态词汇总。
  String get completionLabel {
    if (allFinished) return '完成';
    final pending = unfinishedSubjects;
    if (pending.isNotEmpty) return '未完成：${pending.join('、')}';
    return needsUpdateSummary.isEmpty ? '待完成' : needsUpdateSummary;
  }

  /// 该学生选中范围内的作业**全部**完成。空组不算完成。
  bool get allFinished => items.isNotEmpty && finishedCount == items.length;
}

/// 作业检查的完成度过滤档位。
enum ClassProgressCompletion {
  all(0),
  finished(1),
  unfinished(2);

  const ClassProgressCompletion(this.wire);
  final int wire;
}

/// 按学生聚合 + 科目多选 + 完成度过滤。
///
/// ⚠️ 三处口径不能写反：
///  ① [subjects] 为空 = **全部科目**，不是"一科都不选"；
///  ② 服务端已经按角色剪过科目（任课老师只本科目），客户端这里只按老师
///     **主动勾的科目**再筛一次，不再拿 `scopeSubject` 过滤；
///  ③ [ClassProgressCompletion.unfinished] 的判据是「该学生选中科目里
///     只要有**一份真没交**」，命中的学生**保留他全部选中科目**的作业行
///     —— 老师要看到的是"他哪一科没做"，不是只留那一条。
///     ⚠️ needFix / checking 已交，不算未完成（2026-12-03）。
List<ClassProgressGroup> groupClassProgress(
  List<ClassProgressItemModel> items, {
  Set<String> subjects = const {},
  ClassProgressCompletion completion = ClassProgressCompletion.all,
}) {
  final grouped = <String, ClassProgressGroup>{};
  for (final item in items) {
    if (subjects.isNotEmpty && !subjects.contains(item.subject)) continue;
    final group = grouped.putIfAbsent(
      item.studentId,
      () => ClassProgressGroup(
        studentId: item.studentId,
        studentName: item.studentName,
        items: const [],
      ),
    );
    // Group 是不可变的，按 id 重建一次；一个学生通常只有几份作业。
    grouped[item.studentId] = ClassProgressGroup(
      studentId: group.studentId,
      studentName: group.studentName,
      items: [...group.items, item],
    );
  }
  return grouped.values.where((group) {
    switch (completion) {
      case ClassProgressCompletion.finished:
        return group.allFinished;
      case ClassProgressCompletion.unfinished:
        // 只筛真没交的：已交、AI 要改错题还没重交的 needFix 不算未完成。
        return group.hasUnfinished;
      case ClassProgressCompletion.all:
        return true;
    }
  }).toList()..sort((a, b) => a.studentName.compareTo(b.studentName));
}
