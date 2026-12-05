import 'dart:io';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/student_controller.dart';
import 'package:easy_learn_app/models/homework_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/services/image_storage_service.dart';
import 'package:easy_learn_app/services/local_database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/db_test_helper.dart';

/// 「批改中卡死能自愈」的判据（2026-12-02 建立）。
///
/// ## 背景
/// 2026-12-01 一份数学作业提交后，网关日志显示 `/ai/homework/check` 成功
/// （4 图、15.8s），但客户端那条 `await` 没走完，结果永远没写回，库里
/// 停在 `checking`、`checked_at` 空。`canSubmit` 只放行 pending/needFix ⇒
/// 用户自己点不动，只能干等。
///
/// 修法：加载时把**提交超过 10 分钟仍 checking** 的作业拉回 pending。
///
/// ## 本文件盯三件事
/// 1. 卡死的（提交久远）→ 拉回 pending，能重交；
/// 2. 正在批改的（刚提交）→ **不能**被误拉回（这是阈值闸门存在的理由，
///    去掉时间比较，这条立刻变红）；
/// 3. 拉回要落库 —— 只改内存的话，下次 loadData 又读回 checking。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  Directory? tempDir;

  setUp(() async {
    tempDir = await setUpTestDatabase();
    final auth = Get.put(AuthController());
    auth.currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000001',
      role: 'student',
      avatar: '👦',
    );
  });

  tearDown(() async {
    Get.reset();
    final dir = tempDir;
    if (dir != null) await tearDownTestDatabase(dir);
  });

  /// 造一条作业并强制写成 checking + 指定提交时刻。
  /// 直接改库，模拟「上次进程写了一半就死了」的现场。
  Future<(StudentController, String)> seedChecking({
    required Duration age,
  }) async {
    final controller = StudentController(
      aiCheckDelay: Duration.zero,
      imageStorage: LocalImageStorageService(useMemory: true),
    );
    await controller.loadData();
    await controller.addHomeworks([
      {
        'title': '完成小试卷',
        'subject': '数学',
        'dueAt': DateTime.now(),
        'estimatedMinutes': 20,
        'needsGrading': true,
      },
    ]);
    final id = controller.homeworkList.first.id;
    final db = await LocalDatabaseService.instance.database;
    final changed = await db.update(
      'homework',
      {
        'status': 'checking',
        'submittedAt': DateTime.now().subtract(age).toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    expect(changed, 1, reason: '没改到那一行，下面的断言就是空转');
    return (controller, id);
  }

  group('批改中卡死自愈', () {
    test('提交超过 10 分钟仍 checking → 拉回 pending，可以重交', () async {
      final (controller, id) = await seedChecking(
        age: StudentController.stuckCheckingGrace + const Duration(minutes: 1),
      );

      await controller.loadData();

      final item = controller.homeworkById(id)!;
      expect(item.status, HomeworkStatus.pending);
      expect(
        item.canSubmit,
        isTrue,
        reason: '拉回 pending 的意义就是让孩子能重新提交',
      );
    });

    test('刚提交的 checking（还在批改）→ 保持 checking，不误拉回', () async {
      final (controller, id) = await seedChecking(
        age: const Duration(seconds: 30),
      );

      await controller.loadData();

      expect(
        controller.homeworkById(id)!.status,
        HomeworkStatus.checking,
        reason: 'loadData 会被下拉刷新反复调用；没有时间闸门就会把正在'
            '批改的作业拉回 pending，造成同一作业两次并发批改',
      );
    });

    test('拉回要落库：重新构造 controller 读到的也是 pending', () async {
      final (_, id) = await seedChecking(
        age: StudentController.stuckCheckingGrace + const Duration(minutes: 1),
      );

      await StudentController(
        aiCheckDelay: Duration.zero,
        imageStorage: LocalImageStorageService(useMemory: true),
      ).loadData();

      // 绕过内存，直接查库。
      final db = await LocalDatabaseService.instance.database;
      final rows = await db.query('homework', where: 'id = ?', whereArgs: [id]);
      expect(rows.single['status'], 'pending');
    });

    test('非 checking 的作业不受影响', () async {
      final controller = StudentController(
        aiCheckDelay: Duration.zero,
        imageStorage: LocalImageStorageService(useMemory: true),
      );
      await controller.loadData();
      await controller.addHomeworks([
        {
          'title': '已完成作业',
          'subject': '语文',
          'dueAt': DateTime.now(),
          'estimatedMinutes': 10,
          'needsGrading': false,
        },
      ]);
      final id = controller.homeworkList.first.id;
      final db = await LocalDatabaseService.instance.database;
      await db.update(
        'homework',
        {'status': 'finished'},
        where: 'id = ?',
        whereArgs: [id],
      );

      await controller.loadData();

      expect(controller.homeworkById(id)!.status, HomeworkStatus.finished);
    });
  });
}
