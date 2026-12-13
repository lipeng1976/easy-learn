import 'dart:async';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:easy_learn_app/controllers/reading_controller.dart';
import 'package:easy_learn_app/models/reading_models.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/repositories/reading_repository.dart';
import 'package:easy_learn_app/services/cloud_runtime.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 家长切换孩子时，英文阅读的缓存必须跟着换。
///
/// 真机反馈：切孩子后阅读页/阅读卡仍显示上一个孩子的书和进度，
/// 除非「强行刷新页面」。根因是 ReadingController 是全局单例，
/// 却没有像 ImaController 那样监听 selectedStudentId —— 缓存留在旧孩子身上。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.reset();
    DatabaseService.useCloudRuntime(
      CloudRuntime(config: const DataConfig(baseUrl: 'http://127.0.0.1:8788')),
    );
  });

  tearDown(() {
    DatabaseService.useCloudRuntime(null);
    Get.reset();
  });

  ReadingTask task(String id, String title) => ReadingTask(
        id: id,
        bookId: 'rb_$id',
        bookTitle: title,
        doneLessons: 1,
        totalLessons: 10,
        nextLessonNo: 2,
        readLessonNos: const [1],
      );

  void loginParent() {
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'par_1',
      name: '妈妈',
      phone: '13800000002',
      role: 'parent',
      avatar: '👩',
    );
    // 先放一个空积分控制器，ParentController 的切孩子积分监听才不会连真库。
    Get.put<PointController>(_StubPointController());
  }

  test('切孩子：清掉旧任务、按新 id 重拉，旧任务不再残留', () async {
    loginParent();
    final parent = Get.put<ParentController>(_NoLoadParentController());
    parent.boundStudents.assignAll(const [
      ParentChild(id: 'stu_1', name: '老大'),
      ParentChild(id: 'stu_2', name: '老二'),
    ]);
    parent.selectedStudentId.value = 'stu_1';

    final repo = _Repo(byStudent: {
      'stu_1': [task('rt_1', '老大的书')],
      'stu_2': [task('rt_2', '老二的书')],
    });
    final reading = Get.put(ReadingController(repository: repo));
    await reading.load();
    expect(reading.tasks.single.bookTitle, '老大的书', reason: '前置：当前是老大的任务');

    parent.selectedStudentId.value = 'stu_2';
    await pumpEventQueue(times: 20);

    expect(repo.taskStudentIds, contains('stu_2'), reason: '切孩子后要按新 id 重拉');
    expect(reading.tasks.length, 1);
    expect(
      reading.tasks.single.bookTitle,
      '老二的书',
      reason: '切完还显示老大的书，就是这次真机反馈的 bug',
    );
  });

  test('切孩子：课文/当前任务/记录等按学生缓存一并清空', () async {
    loginParent();
    final parent = Get.put<ParentController>(_NoLoadParentController());
    parent.boundStudents.assignAll(const [
      ParentChild(id: 'stu_1', name: '老大'),
      ParentChild(id: 'stu_2', name: '老二'),
    ]);
    parent.selectedStudentId.value = 'stu_1';

    final repo = _Repo(byStudent: {
      'stu_1': [task('rt_1', '老大的书')],
      'stu_2': [task('rt_2', '老二的书')],
    });
    final reading = Get.put(ReadingController(repository: repo));
    await reading.load();
    // 模拟「上一孩子正在读的课文」还留在缓存里。
    reading.currentTask.value = reading.tasks.single;
    reading.logs.add(_log('l_old'));

    parent.selectedStudentId.value = 'stu_2';
    await pumpEventQueue(times: 20);

    expect(reading.lesson.value, isNull, reason: '旧孩子正在读的课文必须清掉');
    expect(reading.currentTask.value, isNull);
    expect(reading.logs, isEmpty, reason: '记录页缓存也必须按新孩子重来');
  });

  test('旧孩子的迟到响应不能盖掉新孩子的任务', () async {
    loginParent();
    final parent = Get.put<ParentController>(_NoLoadParentController());
    parent.boundStudents.assignAll(const [
      ParentChild(id: 'stu_1', name: '老大'),
      ParentChild(id: 'stu_2', name: '老二'),
    ]);
    parent.selectedStudentId.value = 'stu_1';

    // 老大那次请求用 Completer 卡住，等切完孩子再放行。
    final slow = Completer<List<ReadingTask>>();
    final repo = _Repo(byStudent: {
      'stu_2': [task('rt_2', '老二的书')],
    }, slowStudent: 'stu_1', slow: slow);
    final reading = Get.put(ReadingController(repository: repo));

    unawaited(reading.load());
    await pumpEventQueue(times: 5);
    parent.selectedStudentId.value = 'stu_2';
    await pumpEventQueue(times: 20);
    expect(reading.tasks.single.bookTitle, '老二的书', reason: '前置：新孩子已就位');

    slow.complete([task('rt_1', '老大的迟到响应')]);
    await pumpEventQueue(times: 20);

    expect(
      reading.tasks.single.bookTitle,
      '老二的书',
      reason: '旧请求晚到时不能把新孩子的任务覆盖掉',
    );
  });

  test('学生端（无 ParentController）不订阅、不报错', () async {
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_1',
      name: '林小宇',
      phone: '13800000001',
      role: 'student',
      avatar: '🧒',
    );
    final repo = _Repo(byStudent: {
      'stu_1': [task('rt_1', '我的书')],
    });
    // 没有 ParentController：onInit 里应跳过订阅。
    final reading = Get.put(ReadingController(repository: repo));
    await reading.load();
    expect(reading.tasks.length, 1);
    expect(repo.taskStudentIds, contains('stu_1'), reason: '学生端仍按登录人自己取数');
  });
}

class _NoLoadParentController extends ParentController {
  @override
  Future<void> loadData() async {}
}

/// 切 selectedStudentId 会触发 ParentController 里的积分监听；换成空仓储，
/// 否则它会连真库报 400，污染本用例（这里要盯的是阅读缓存，不是积分）。
class _StubPointController extends PointController {
  _StubPointController() : super(repository: _StubPointRepo());
}

class _StubPointRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async => [];

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => [];

  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async => const [];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async => null;

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}

  @override
  Future<void> upsertPointRule(PointRule rule) async {}
}

class _Repo implements ReadingRepository {
  _Repo({required this.byStudent, this.slowStudent, this.slow});

  final Map<String, List<ReadingTask>> byStudent;
  final String? slowStudent;
  final Completer<List<ReadingTask>>? slow;

  final List<String?> taskStudentIds = [];

  @override
  Future<List<ReadingTask>> listTasks({String? studentId}) async {
    taskStudentIds.add(studentId);
    if (studentId == slowStudent && slow != null) return slow!.future;
    return byStudent[studentId] ?? const [];
  }

  @override
  Future<ReadingLogPage> listLogs({
    String? studentId,
    String? from,
    String? to,
    int limit = 50,
    int offset = 0,
  }) async =>
      const ReadingLogPage();

  Never _unused() => throw UnimplementedError('本用例不该调这个方法');

  @override
  Future<List<ReadingAvailableBook>> listAvailableBooks({String? studentId}) async =>
      _unused();

  @override
  Future<ReadingImportResult> importBook({
    required String mediaId,
    String? studentId,
    String fileName = '',
    String title = '',
  }) async =>
      _unused();

  @override
  Future<List<ReadingBook>> listBooks({String? studentId}) async => _unused();

  @override
  Future<List<ReadingLessonSummary>> listLessons({
    required String bookId,
    String? studentId,
  }) async =>
      _unused();

  @override
  Future<ReadingLesson> getLesson({
    required String bookId,
    required int lessonNo,
    String? studentId,
  }) async =>
      _unused();

  @override
  Future<({ReadingTask task, bool created})> createTask({
    required String bookId,
    String? studentId,
  }) async =>
      _unused();

  @override
  Future<ReadingReadResult> readLesson({
    required String taskId,
    required int lessonNo,
    required String day,
    String? studentId,
    int durationSec = 0,
    int basePoints = 0,
  }) async =>
      _unused();

  @override
  Future<ReadingTask> cancelTask({required String taskId, String? studentId}) async =>
      _unused();
}

ReadingLogEntry _log(String id) => ReadingLogEntry(
      id: id,
      taskId: 'rt_1',
      bookId: 'rb_1',
      bookTitle: '旧书',
      lessonNo: 1,
      day: '2026-12-06',
      lessonTitle: 'Lesson 1',
      readAt: DateTime(2026, 12, 6),
    );
