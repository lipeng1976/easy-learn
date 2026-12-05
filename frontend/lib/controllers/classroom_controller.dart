import 'package:get/get.dart';

import '../models/classroom_model.dart';
import '../services/database_service.dart';
import '../services/http_classroom_repository.dart';

/// 班级页状态。注入仓库是为了单测能塞假实现（与其余控制器同一条规矩）。
///
/// 没有本地实现：班级是"另一个人的作业"，纯本地模式下 [get _repository] 会抛
/// 一句明确的话，而不是静默返回空列表让人以为"还没加入班级"。
class ClassroomController extends GetxController {
  ClassroomController({HttpClassroomRepository? repository})
    : _injected = repository;

  final HttpClassroomRepository? _injected;

  HttpClassroomRepository get _repository =>
      _injected ??
      DatabaseService.cloud?.classrooms ??
      (throw StateError('班级功能需要连接服务端，请检查服务器设置'));

  final classrooms = <ClassroomModel>[].obs;
  final members = <ClassroomMemberModel>[].obs;
  final teachers = <ClassTeacherModel>[].obs;
  final pendingTeachers = <ClassTeacherModel>[].obs;
  final pendingStudents = <ClassPendingStudentModel>[].obs;
  final inbox = <ClassInboxItemModel>[].obs;
  final sent = <ClassHomeworkShareModel>[].obs;
  final progress = <ClassProgressItemModel>[].obs;
  final announcements = <ClassAnnouncementModel>[].obs;
  final progressDay = ''.obs;
  final progressIsHead = false.obs;
  final progressSubject = ''.obs;
  final busy = false.obs;
  final message = ''.obs;

  /// 学生页只拉收件箱与发件箱；老师页只拉自己的班。两边不共用数据。
  Future<void> loadFor(String role) async {
    busy.value = true;
    try {
      classrooms.value = await _repository.listClassrooms();
      if (role == 'student') {
        inbox.value = await _repository.listInbox();
        sent.value = await _repository.listSentShares();
      }
      message.value = '';
    } catch (e) {
      message.value = '班级信息加载失败：$e';
    } finally {
      busy.value = false;
    }
  }

  Future<ClassroomModel?> createClassroom(
    String name, {
    required String schoolCode,
    required String classNo,
  }) async {
    busy.value = true;
    try {
      final created = await _repository.createClassroom(
        name.trim(),
        schoolCode: schoolCode.trim(),
        classNo: classNo.trim(),
      );
      await loadFor('teacher');
      return created;
    } catch (e) {
      message.value = '建班失败：$e';
      return null;
    } finally {
      busy.value = false;
    }
  }

  /// 返回 `true` = 申请已成功提交（已入班，或已排队等班主任通过）。
  /// 注意文案要在 loadFor 之后写：loadFor 成功时会清空 message，
  /// 先写后清会让用户只看到一个空白提示。
  Future<bool> apply(String code) async {
    busy.value = true;
    try {
      final result = await _repository.requestJoin(code.trim().toUpperCase());
      await loadFor('student');
      if (result.pending) {
        message.value = '已申请，等班主任通过';
      } else if (result.joined && result.inClass) {
        message.value = '已加入班级';
      } else {
        message.value = '你已经在这个班里了';
      }
      return result.joined || result.pending || result.inClass;
    } catch (e) {
      message.value = '加入失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<void> loadMembers(String classroomId) async {
    busy.value = true;
    try {
      members.value = await _repository.listMembers(classroomId);
    } catch (e) {
      message.value = '成员列表加载失败：$e';
    } finally {
      busy.value = false;
    }
  }

  /// 待确认的学生入班申请。不设 busy：它可能和成员/进度一起并发加载。
  Future<void> loadPendingStudents(String classroomId) async {
    try {
      pendingStudents.value = await _repository.listPendingStudents(
        classroomId,
      );
    } catch (e) {
      message.value = '待确认申请加载失败：$e';
    }
  }

  /// 班主任开关入班认证。关闭时服务端把 pending 自动转 active。
  Future<bool> setApproval(String classroomId, bool requireApproval) async {
    busy.value = true;
    try {
      // 仓库只在不成功时抛错；`requireApproval` 是新值，不能当 bool 成功标记。
      await _repository.setApproval(classroomId, requireApproval);
      await loadFor('teacher');
      await loadPendingStudents(classroomId);
      message.value = requireApproval ? '已开启入班认证' : '已关闭入班认证';
      return true;
    } catch (e) {
      message.value = '设置失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<bool> decideStudent(
    String classroomId,
    String memberId,
    ClassTeacherDecision action,
  ) async {
    busy.value = true;
    try {
      final status = await _repository.decideStudent(
        classroomId,
        action,
        memberId: memberId,
      );
      await loadPendingStudents(classroomId);
      if (status == 'active') await loadMembers(classroomId);
      message.value = action == ClassTeacherDecision.approve
          ? '已同意入班'
          : '已拒绝申请';
      return true;
    } catch (e) {
      message.value = '处理申请失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  /// 一次发布多份作业（默认全选由页面负责）。
  Future<bool> publish({
    required String classroomId,
    required List<String> homeworkIds,
  }) async {
    if (homeworkIds.isEmpty) {
      message.value = '没有要发布的作业';
      return false;
    }
    busy.value = true;
    try {
      final result = await _repository.publishHomework(
        classroomId: classroomId,
        homeworkIds: homeworkIds,
      );
      // loadFor 成功时会清空 message，所以提示必须写在它之后，
      // 否则"发布成功 / 已经发过"都会被静默清掉（2026-12-03 踩过）。
      await loadFor('student');
      message.value = !result.fresh
          ? '这些作业之前都发过了'
          : result.skippedCount > 0
              ? '已发布 ${result.publishedCount} 份到班级，'
                  '${result.skippedCount} 份之前发过已跳过'
              : '已发布 ${result.publishedCount} 份作业到班级';
      return result.fresh;
    } catch (e) {
      message.value = '发布失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  /// 接受 → 返回新建的**全部**作业 id（供调用方跳到作业 tab）；忽略 → 空列表。
  Future<List<String>> respond(String receiptId, ClassInboxAction action) async {
    busy.value = true;
    try {
      final ids = await _repository.respondToShare(
        receiptId: receiptId,
        action: action,
      );
      message.value = action == ClassInboxAction.accepted
          ? '已把 ${ids.length} 份作业加入我的作业'
          : '已忽略';
      await loadFor('student');
      return ids;
    } catch (e) {
      message.value = '操作失败：$e';
      return const [];
    } finally {
      busy.value = false;
    }
  }

  // ===== 任课老师（迁移 037）=====

  /// 老师凭班级号申请。pending 要等班主任确认，不是立刻进班。
  Future<bool> applyTeacher(String code) async {
    busy.value = true;
    try {
      final applied = await _repository.applyTeacher(code.trim().toUpperCase());
      message.value = applied ? '已申请，等班主任确认' : '你已经在这个班里了';
      await loadFor('teacher');
      return applied;
    } catch (e) {
      message.value = '申请失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<void> loadTeachers(String classroomId) async {
    busy.value = true;
    try {
      teachers.value = await _repository.listTeachers(classroomId);
      pendingTeachers.value = await _repository.listTeachers(
        classroomId,
        status: 'pending',
      );
    } catch (e) {
      message.value = '教师列表加载失败：$e';
    } finally {
      busy.value = false;
    }
  }

  Future<bool> decideTeacher(
    String classroomId,
    String teacherId,
    ClassTeacherDecision action,
  ) async {
    busy.value = true;
    try {
      final status = await _repository.decideTeacher(
        classroomId,
        teacherId,
        action,
      );
      message.value = action == ClassTeacherDecision.approve ? '已通过' : '已拒绝';
      await loadTeachers(classroomId);
      return status.isNotEmpty;
    } catch (e) {
      message.value = '处理申请失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<bool> transferHead(String classroomId, String teacherId) async {
    busy.value = true;
    try {
      final updated = await _repository.transferHead(classroomId, teacherId);
      await loadFor('teacher');
      message.value = '班主任已转给 ${updated.name}';
      return true;
    } catch (e) {
      message.value = '转让失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  /// 老师查看某个班的当天作业完成情况。科目剪裁只在服务端做。
  Future<void> loadProgress(String classroomId, {String? date}) async {
    busy.value = true;
    try {
      final result = await _repository.progress(classroomId, date: date);
      progress.value = result.items;
      progressDay.value = result.day;
      progressIsHead.value = result.isHead;
      progressSubject.value = result.scopeSubject;
    } catch (e) {
      message.value = '作业完成情况加载失败：$e';
    } finally {
      busy.value = false;
    }
  }

  // ===== 班级公告（迁移 038，有效期见迁移 041）=====

  /// 已过期的历史公告：只在「历史公告」里翻得到，不再打扰学生。
  /// （当前有效的在构造函数区那个 `announcements`，迁移 038 就在了。）
  final announcementHistory = <ClassAnnouncementModel>[].obs;

  /// 一次把「当前 + 历史」都取回来再分段。
  ///
  /// 为什么不发两次请求：两次之间正好有一条到期时，它会在第一份结果里算
  /// 「当前」、在第二份里算「历史」，页面上要么重复要么凭空少一条。
  /// 服务端用同一个 `now()` 判定，一次请求天然自洽。
  Future<void> loadAnnouncements(String classroomId) async {
    busy.value = true;
    try {
      final all = await _repository.listAnnouncements(
        classroomId,
        includeExpired: true,
      );
      final split = splitAnnouncements(all);
      announcements.value = split.active;
      announcementHistory.value = split.expired;
    } catch (e) {
      message.value = '班级公告加载失败：$e';
    } finally {
      busy.value = false;
    }
  }

  /// 按服务端给的 `expired` 标记分段（不自己比时间：手机时钟不可信）。
  ///
  /// 抽成纯函数是为了能直接证伪「过期混进当前」——把它改坏，判据必须变红。
  static ({List<ClassAnnouncementModel> active, List<ClassAnnouncementModel> expired})
  splitAnnouncements(Iterable<ClassAnnouncementModel> all) {
    final active = <ClassAnnouncementModel>[];
    final expired = <ClassAnnouncementModel>[];
    for (final item in all) {
      (item.expired ? expired : active).add(item);
    }
    return (active: active, expired: expired);
  }

  /// 返回 true = 真的发出去了；失败看 [message]。
  Future<bool> publishAnnouncement(
    String classroomId,
    String content, {
    int expiresInDays = 7,
  }) async {
    final text = content.trim();
    if (text.isEmpty) {
      message.value = '公告内容不能为空';
      return false;
    }
    if (text.length > 500) {
      message.value = '公告最多 500 个字';
      return false;
    }
    if (expiresInDays < 1 || expiresInDays > 365) {
      message.value = '公告有效期应为 1～365 天';
      return false;
    }
    busy.value = true;
    try {
      await _repository.publishAnnouncement(
        classroomId,
        text,
        expiresInDays: expiresInDays,
      );
      message.value = '公告已发布，$expiresInDays 天后自动下架';
      await loadAnnouncements(classroomId);
      return true;
    } catch (e) {
      message.value = '发布公告失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<bool> retractAnnouncement(String classroomId, String id) async {
    busy.value = true;
    try {
      final ok = await _repository.retractAnnouncement(id);
      message.value = ok ? '公告已撤回' : '公告撤回失败';
      await loadAnnouncements(classroomId);
      return ok;
    } catch (e) {
      message.value = '撤回公告失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<bool> setStudentNo(
    String classroomId,
    String studentId,
    String studentNo,
  ) async {
    busy.value = true;
    try {
      await _repository.setStudentNo(classroomId, studentId, studentNo);
      message.value = '学号已保存';
      await loadMembers(classroomId);
      return true;
    } catch (e) {
      message.value = '学号保存失败：$e';
      return false;
    } finally {
      busy.value = false;
    }
  }
}
