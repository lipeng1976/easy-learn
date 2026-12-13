import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/controllers/reading_controller.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/reading_models.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/student/reading_page.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:easy_learn_app/repositories/reading_repository.dart';
import 'package:easy_learn_app/services/cloud_runtime.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/database_service.dart';
import 'package:easy_learn_app/services/server_tts.dart';
import 'package:easy_learn_app/services/speech_rate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 英文阅读「满 5 分钟 = 一次有效阅读 + 一笔积分」的判据。
///
/// 盯的是四类静默失败：
///  · 没读满就能打卡领分（门槛只在界面上做，controller / 服务端没守）；
///  · 分按客户端算的记，而不是服务端回的；
///  · 断网重试重复记账（防重键没绑 reading_log 那一行）；
///  · 计时不会随页面状态停（切后台也在涨，等于放一边就能领分）。

class _FakeReadingRepo implements ReadingRepository {
  _FakeReadingRepo({this.result});

  ReadingReadResult? result;
  int readCalls = 0;
  int? lastDurationSec;
  int? lastBasePoints;

  final ReadingTask task = ReadingTask(
    id: 'rt_1',
    bookId: 'rb_1',
    bookTitle: '英语读本',
    doneLessons: 0,
    totalLessons: 5,
    nextLessonNo: 1,
  );

  ReadingReadResult _defaultResult() => ReadingReadResult(
        task: ReadingTask(
          id: 'rt_1',
          bookId: 'rb_1',
          bookTitle: '英语读本',
          doneLessons: 1,
          totalLessons: 5,
          nextLessonNo: 2,
          readLessonNos: const [1],
        ),
        logId: 'rg_1',
        points: 5,
      );

  @override
  Future<List<ReadingTask>> listTasks({String? studentId}) async => [task];

  @override
  Future<ReadingLesson> getLesson({
    required String bookId,
    required int lessonNo,
    String? studentId,
  }) async =>
      ReadingLesson(
        lessonNo: lessonNo,
        title: 'Lesson $lessonNo',
        body: 'Tom is a little boy.',
        charCount: 19,
      );

  @override
  Future<List<ReadingAvailableBook>> listAvailableBooks({String? studentId}) async => const [];

  @override
  Future<ReadingImportResult> importBook({
    required String mediaId,
    String? studentId,
    String fileName = '',
    String title = '',
  }) async =>
      throw UnimplementedError();

  @override
  Future<List<ReadingBook>> listBooks({String? studentId}) async => const [];

  @override
  Future<List<ReadingLessonSummary>> listLessons({
    required String bookId,
    String? studentId,
  }) async =>
      const [];

  @override
  Future<({ReadingTask task, bool created})> createTask({
    required String bookId,
    String? studentId,
  }) async =>
      throw UnimplementedError();

  @override
  Future<ReadingReadResult> readLesson({
    required String taskId,
    required int lessonNo,
    required String day,
    String? studentId,
    int durationSec = 0,
    int basePoints = 0,
  }) async {
    readCalls++;
    lastDurationSec = durationSec;
    lastBasePoints = basePoints;
    return result ?? _defaultResult();
  }

  @override
  Future<ReadingTask> cancelTask({required String taskId, String? studentId}) async =>
      throw UnimplementedError();

  @override
  Future<ReadingLogPage> listLogs({
    String? studentId,
    String? from,
    String? to,
    int limit = 50,
    int offset = 0,
  }) async =>
      const ReadingLogPage();
}

class _FakePointRepo implements PointRepository {
  _FakePointRepo({this.rules = const <PointRule>[], this.failInsert = false});

  final List<PointRule> rules;
  final bool failInsert;
  final List<PointLedgerEntry> entries = <PointLedgerEntry>[];

  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async =>
      List<PointLedgerEntry>.unmodifiable(entries.reversed);

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async => rules;

  @override
  Future<void> upsertPointRule(PointRule rule) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async {
    for (final entry in entries) {
      if (entry.studentId == studentId &&
          entry.idempotencyKey == idempotencyKey &&
          entry.reversedAt == null) {
        return entry;
      }
    }
    return null;
  }

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async {
    if (failInsert) throw StateError('积分仓库挂了');
    if (await findActivePointEntry(
          studentId: entry.studentId,
          idempotencyKey: entry.idempotencyKey,
        ) !=
        null) {
      return false;
    }
    entries.add(entry);
    return true;
  }

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}

  // 本文件只测发分，用不到行为配置；返回空表等价于「没配过行为」。
  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async => const [];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}
}

class _Harness {
  _Harness({
    List<PointRule> rules = const <PointRule>[],
    bool failInsert = false,
    ReadingReadResult? result,
  })  : reading = _FakeReadingRepo(result: result),
        pointRepo = _FakePointRepo(rules: rules, failInsert: failInsert) {
    points = PointController(repository: pointRepo);
    controller = ReadingController(
      repository: reading,
      pointRepository: pointRepo,
      points: points,
    );
  }

  final _FakeReadingRepo reading;
  final _FakePointRepo pointRepo;
  late final PointController points;
  late final ReadingController controller;

  Future<ReadingReadResult?> mark({int seconds = 300}) async {
    controller.readingSeconds.value = seconds;
    return controller.markRead(reading.task, studentId: 'stu_1');
  }
}

PointRule _rule({int points = 5, bool enabled = true}) => PointRule(
      studentId: 'stu_1',
      action: PointAction.readingCompleted,
      points: points,
      enabled: enabled,
      updatedAt: DateTime(2026, 12, 12),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.reset();
    SpeechRateSettings.resetForTest();
    ServerTts.state.value = ServerSpeechState.idle;
    ServerTts.error.value = null;
    DatabaseService.useCloudRuntime(
      CloudRuntime(config: const DataConfig(baseUrl: 'http://127.0.0.1:8788')),
    );
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_1',
      name: '林小宇',
      phone: '13800000002',
      role: 'student',
      avatar: '🧒',
    );
  });

  tearDown(() {
    DatabaseService.useCloudRuntime(null);
    ServerTts.state.value = ServerSpeechState.idle;
    ServerTts.error.value = null;
    Get.reset();
  });

  group('门槛与定价', () {
    test('差一秒：controller 直接挡住，不发请求也不发分', () async {
      final h = _Harness();
      expect(h.controller.canMarkRead, isFalse);
      expect(h.controller.readingRemainingSec, 300);

      final r = await h.mark(seconds: 299);

      expect(r, isNull);
      expect(h.reading.readCalls, 0);
      expect(h.pointRepo.entries, isEmpty);
    });

    test('满 5 分钟：打卡带上真实时长与家长配置的基础分', () async {
      final h = _Harness(rules: [_rule(points: 8)]);
      expect(h.controller.canMarkRead, isFalse);

      final r = await h.mark();

      expect(r, isNotNull);
      expect(h.reading.readCalls, 1);
      expect(h.reading.lastDurationSec, 300);
      expect(h.reading.lastBasePoints, 8, reason: '基础分来自家长设置，不是写死 5');
    });

    test('家长关掉这项：基础分传 0，服务端也就不发分', () async {
      final h = _Harness(rules: [_rule(enabled: false)]);
      await h.mark();

      expect(h.reading.lastBasePoints, 0);
    });

    test('没配过时回退默认 5 分', () async {
      final h = _Harness();
      await h.mark();

      expect(h.reading.lastBasePoints, 5);
      expect(PointAction.readingCompleted.defaultPoints, 5);
    });

    test('门槛常量与边界', () {
      expect(ReadingController.readingMinimumSec, 300);
      final h = _Harness();
      h.controller.readingSeconds.value = 299;
      expect(h.controller.canMarkRead, isFalse);
      expect(h.controller.readingRemainingSec, 1);
      h.controller.readingSeconds.value = 300;
      expect(h.controller.canMarkRead, isTrue);
      expect(h.controller.readingRemainingSec, 0);
      h.controller.readingSeconds.value = 999;
      expect(h.controller.readingRemainingSec, 0, reason: '不能给出负的倒计时');
    });
  });

  group('发分链路', () {
    test('按服务端回的分入账，键绑 reading_log 那一行', () async {
      final h = _Harness(result: const ReadingReadResult(
        task: ReadingTask(id: 'rt_1', bookId: 'rb_1', bookTitle: '英语读本',
            doneLessons: 1, totalLessons: 5, nextLessonNo: 2),
        logId: 'rg_1',
        points: 8,
      ));

      await h.mark();

      expect(h.pointRepo.entries, hasLength(1));
      final entry = h.pointRepo.entries.single;
      expect(entry.action, PointAction.readingCompleted.code);
      expect(entry.points, 8, reason: '以服务端 points 为准，不用本地预期值');
      expect(entry.idempotencyKey, PointController.readingKey('rg_1'));
      expect(entry.refType, 'reading');
      expect(entry.refId, 'rg_1');
      expect(entry.reason, contains('英语读本'));
    });

    test('服务端回 0 分 / 空 logId 时一笔都不记', () async {
      final zero = _Harness(result: const ReadingReadResult(
        task: ReadingTask(id: 'rt_1', bookId: 'rb_1', bookTitle: '英语读本',
            doneLessons: 1, totalLessons: 5, nextLessonNo: 2),
        logId: 'rg_1', points: 0,
      ));
      await zero.mark();
      expect(zero.pointRepo.entries, isEmpty);

      final noId = _Harness(result: const ReadingReadResult(
        task: ReadingTask(id: 'rt_1', bookId: 'rb_1', bookTitle: '英语读本',
            doneLessons: 1, totalLessons: 5, nextLessonNo: 2),
        points: 5,
      ));
      await noId.mark();
      expect(noId.pointRepo.entries, isEmpty, reason: '没有锚点就不能记账');
    });

    test('断网重试同一篇：同一个 logId 只记一笔', () async {
      final h = _Harness();
      await h.mark();
      await h.mark();

      expect(h.reading.readCalls, 2);
      expect(h.pointRepo.entries, hasLength(1));
    });

    test('记账失败不改打卡结果 —— 记录已存好，分是奖励不是真相', () async {
      final h = _Harness(failInsert: true);

      final r = await h.mark();

      expect(r, isNotNull, reason: '不能把成功的打卡变成失败');
      expect(h.pointRepo.entries, isEmpty);
    });
  });

  group('新动作与回包解析', () {
    test('英文阅读完成进设置表，落库标识稳定', () {
      expect(kConfigurablePointActions, contains(PointAction.readingCompleted));
      expect(PointAction.readingCompleted.code, 'readingCompleted');
      expect(PointAction.readingCompleted.label, isNotEmpty);
      expect(PointAction.readingCompleted.hint, contains('5 分钟'));
      expect(PointAction.readingCompleted.isDeduction, isFalse);
      expect(pointActionLabel('readingCompleted'), '英文阅读完成');
    });

    test('打卡回包带 logId / points；老服务端没有时安全回退', () {
      final fresh = ReadingReadResult.fromJson({
        'task': {'id': 'rt_1', 'bookId': 'rb_1', 'bookTitle': '英语读本',
          'doneLessons': 1, 'totalLessons': 5, 'nextLessonNo': 2},
        'logId': 'rg_1', 'points': 8,
      });
      expect(fresh.logId, 'rg_1');
      expect(fresh.points, 8);

      final old = ReadingReadResult.fromJson({
        'task': {'id': 'rt_1', 'bookId': 'rb_1', 'doneLessons': 1,
          'totalLessons': 5, 'nextLessonNo': 2},
      });
      expect(old.logId, '');
      expect(old.points, 0);
    });

    test('打卡记录回传本次时长与积分，历史行缺省为 0', () {
      final log = ReadingLogEntry.fromJson({
        'id': 'rg_1', 'taskId': 'rt_1', 'bookId': 'rb_1', 'lessonNo': 1,
        'day': '2026-12-12', 'durationSec': 312, 'points': 5,
      });
      expect(log.durationSec, 312);
      expect(log.points, 5);
      final old = ReadingLogEntry.fromJson({'id': 'rg_0', 'day': '2026-11-01'});
      expect(old.durationSec, 0);
      expect(old.points, 0);
    });
  });

  group('阅读页倒计时', () {
    Future<ReadingController> pumpPage(WidgetTester tester) async {
      Get.put(ReadingController(
        repository: _FakeReadingRepo(),
        pointRepository: _FakePointRepo(),
        points: PointController(repository: _FakePointRepo()),
      ));
      await tester.pumpWidget(const GetMaterialApp(home: ReadingPage()));
      await tester.pumpAndSettle();
      return Get.find<ReadingController>();
    }

    testWidgets('刚打开：按钮灰着并显示还差 5:00，不给孩子一个哑按钮', (tester) async {
      await pumpPage(tester);

      expect(find.text('阅读中 0:00 / 5:00'), findsOneWidget);
      expect(find.textContaining('还需阅读 5:00'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.ancestor(of: find.text('阅读中 0:00 / 5:00'), matching: find.byType(FilledButton)),
      );
      expect(button.onPressed, isNull);
      expect(find.text('我读完了，打卡'), findsNothing);
    });

    testWidgets('计时真在走：推进 1 秒后倒计时跟着变', (tester) async {
      final c = await pumpPage(tester);
      expect(c.readingSeconds.value, 0);

      await tester.pump(const Duration(seconds: 1));

      expect(c.readingSeconds.value, 1);
      expect(find.text('阅读中 0:01 / 5:00'), findsOneWidget,
          reason: 'Obx 必须追踪 readingSeconds，否则界面一直停在 0:00');
    });

    testWidgets('差一秒仍不可打卡，满 5 分钟按钮才活', (tester) async {
      final c = await pumpPage(tester);

      c.readingSeconds.value = 299;
      await tester.pump();
      expect(find.text('阅读中 4:59 / 5:00'), findsOneWidget);
      expect(find.text('我读完了，打卡'), findsNothing);
      final locked = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('阅读中 4:59 / 5:00'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(locked.onPressed, isNull, reason: '差一秒也不能点');

      c.readingSeconds.value = 300;
      await tester.pump();
      expect(find.text('我读完了，打卡'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.ancestor(of: find.text('我读完了，打卡'), matching: find.byType(FilledButton)),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('切后台停表、回来接着计（不白读也不白送分）', (tester) async {
      final c = await pumpPage(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(c.readingSeconds.value, 1);

      c.pauseReadingTimer();
      await tester.pump(const Duration(seconds: 10));
      expect(c.readingSeconds.value, 1, reason: '后台那 10 秒不能算阅读');

      c.resumeReadingTimer();
      await tester.pump(const Duration(seconds: 1));
      expect(c.readingSeconds.value, 2, reason: '回来接着读，之前读的不清零');
    });
  });
}
