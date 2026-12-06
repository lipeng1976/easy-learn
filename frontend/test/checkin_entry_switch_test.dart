import 'package:easy_learn_app/controllers/checkin_entry_state.dart';
import 'package:easy_learn_app/controllers/parent_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/models/checkin_models.dart';
import 'package:easy_learn_app/repositories/checkin_repository.dart';
import 'package:easy_learn_app/services/cloud_runtime.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 打卡进度卡（入口卡）在家长切孩子时必须重拉（2026-12-06）。
///
/// 这个控制器按 studentId 分桶缓存进度，但原来只在 `initState` 用当时的
/// id 拉一次。计划 tab 常驻，切 tab 回来不会重建 —— 家长切到老二后，
/// 卡片要么查老大的桶、要么查一个从没加载过的空桶显示「还没有题」。
///
/// 判据打在**仓储被按新 id 查询**上，不是「map 里有没有键」：
/// 手动塞一个桶进去也能让键存在，但那不是切孩子真的重拉。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  setUp(() {
    Get.reset();
    // load() 里有 `!isCloud → return` 的守卫，测试要验的就是它真的去查了，
    // 必须挂一个云端运行时；本地库在 flutter test 里没有 path_provider。
    DatabaseService.useCloudRuntime(
      CloudRuntime(config: const DataConfig(baseUrl: 'http://127.0.0.1:8788')),
    );
  });
  tearDown(() {
    DatabaseService.useCloudRuntime(null);
    Get.reset();
  });

  test('切孩子：清掉旧桶并按新 id 重拉进度', () async {
    // ParentController.onInit 的切孩子 ever 会去拉积分账本，
    // 用一个静默仓储替身挡住，避免它连真库。
    Get.put<PointController>(_StubPointController());
    final parent = Get.put<ParentController>(_QuietParentController());
    parent.boundStudents.assignAll(const [
      ParentChild(id: 'stu_1', name: '老大'),
      ParentChild(id: 'stu_2', name: '老二'),
    ]);
    parent.selectedStudentId.value = 'stu_1';

    final repo = _StubRepo();
    final entry = Get.put(CheckinEntryState(repository: repo));
    // 手动塞一份老大的进度，模拟「之前加载过」。
    entry.progressByStudent['stu_1'] =
        const CheckinProgress(pending: 3, total: 5);

    parent.selectedStudentId.value = 'stu_2';
    await pumpEventQueue(times: 20);

    expect(
      repo.queriedStudents,
      contains('stu_2'),
      reason: '切孩子后必须按新 id 查服务端，不能只靠本地桶',
    );
    expect(
      repo.queriedStudents.where((id) => id == 'stu_2').length,
      greaterThanOrEqualTo(1),
    );
  });

  test('换账号清残留：所有孩子的桶都清空', () async {
    final entry = Get.put(CheckinEntryState(repository: _StubRepo()));
    entry.progressByStudent['stu_1'] =
        const CheckinProgress(pending: 1, total: 2);
    entry.pendingByStudent['stu_1'] = const [];

    entry.resetForAccountSwitch();

    expect(entry.progressByStudent, isEmpty);
    expect(entry.pendingByStudent, isEmpty);
  });
}

class _QuietParentController extends ParentController {
  @override
  Future<void> loadData() async {}
}

/// 积分账本的静默替身：切孩子 ever 会调 loadFor，不能让它连真库。
class _StubPointController extends PointController {
  @override
  Future<void> loadFor(String studentId, {bool force = false}) async {}
}

/// 只记账不连库：两次查询分别返回空页。
class _StubRepo implements CheckinRepository {
  final List<String> queriedStudents = [];

  @override
  Future<CheckinQuizPage> getQuizzes({
    String? studentId,
    CheckinQuizStatus status = CheckinQuizStatus.all,
    String subject = '',
    int limit = 0,
    int offset = 0,
  }) async {
    queriedStudents.add(studentId ?? '');
    return CheckinQuizPage.empty;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
