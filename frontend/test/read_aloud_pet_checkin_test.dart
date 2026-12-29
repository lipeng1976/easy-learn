import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/point_controller.dart';
import 'package:easy_learn_app/controllers/read_aloud_controller.dart';
import 'package:easy_learn_app/models/point_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/student/read_aloud_page.dart';
import 'package:easy_learn_app/pet/data/dialogue_repository.dart';
import 'package:easy_learn_app/pet/domain/event_bus.dart';
import 'package:easy_learn_app/pet/domain/pet_controller.dart';
import 'package:easy_learn_app/pet/domain/points_ledger.dart';
import 'package:easy_learn_app/pet/models/pet_ledger_entry.dart';
import 'package:easy_learn_app/pet/models/pet_state.dart';
import 'package:easy_learn_app/pet/publishers.dart';
import 'package:easy_learn_app/pet/repositories/pet_repository.dart';
import 'package:easy_learn_app/pet/services/pet_speech.dart';
import 'package:easy_learn_app/pet/theme/pet_theme.dart';
import 'package:easy_learn_app/pet/widgets/pet_checkin_overlay.dart';
import 'package:easy_learn_app/repositories/point_repository.dart';
import 'package:easy_learn_app/services/database_service.dart';
import 'package:easy_learn_app/services/read_aloud_recorder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/db_test_helper.dart';

/// 朗读打卡完成 → 萌宠出来鼓励（和做题打卡同一条爬出演出）。
///
/// 朗读不判断题目对错：只要打卡记录存下来了，就一律鼓励 ——
/// 语气恒为 praise、台词来自朗读鼓励池（不是「全对」那几句），
/// 也不挂费曼复述入口、不走打卡鱼干奖励。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  tearDown(Get.reset);

  void registerStudent() {
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000003',
      role: 'student',
      avatar: '🧑',
    );
  }

  Future<PetController> registerPet() async {
    Get.put(PointController(repository: _EmptyPointRepo()));
    final bus = Get.put(PetEventBus());
    final repo = _FakePetRepo();
    final ledger = Get.put(
      PointsLedger(repository: repo, studentId: () => 'stu_001'),
    );
    final pet = Get.put(
      PetController(
        ledger: ledger,
        bus: bus,
        dialogues: DialogueRepository(),
        repository: repo,
        studentId: () => 'stu_001',
      ),
    );
    await pet.init();
    pet.previewAdopted();
    return pet;
  }

  group('朗读打卡控制器', () {
    test('stop 成功落库 → 发朗读鼓励事件并暴露 lastSavedLogId / 积分', () async {
      final dir = await createIsolatedTestDir('easy_learn_ra_pet_');
      addTearDown(() async {
        await DatabaseService.resetForTesting();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      pointPathProviderTo(dir);
      await DatabaseService.resetForTesting();

      registerStudent();
      final pet = await registerPet();
      final rec = _FakeRecorder();
      final c = Get.put(ReadAloudController(
        recorderFactory: () => rec,
        pathProvider: () async => 'C:/tmp/ra_missing_${DateTime.now().microsecondsSinceEpoch}.m4a',
      ));

      await c.start();
      expect(c.recording.value, isTrue, reason: '前置：录音已开始');
      // Stopwatch 按真实时间走：等满 1 秒才达到记一条记录的门槛。
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final saved = await c.stop();

      expect(saved, isTrue, reason: '前置：这次朗读记录确实保存成功');
      expect(c.lastSavedLogId.value, isNotEmpty);
      expect(c.lastSavedLogId.value, c.logs.first.id,
          reason: '浮层幂等键就取这次落库的记录 id');
      expect(c.lastSavedPoints.value, c.logs.first.points,
          reason: '浮层展示的积分取服务端返回的那一笔');
      expect(pet.lastCheckinQuizId.value, c.lastSavedLogId.value,
          reason: '鼓励台词必须在浮层挂出前就到位（waitForCheckin 的闸）');
      expect(pet.bubbleTone.value, PetCheckinTone.praise);
      expect(pet.bubbleText.value, isNotEmpty);
      expect(pet.bubbleText.value.contains('朗读'),
          isTrue,
          reason: '应是朗读鼓励池的台词，实际「${pet.bubbleText.value}」');
      expect(pet.feynmanOpen.value, isFalse,
          reason: '朗读不判对错，不该挂「纠正她」入口');
    });
  });

  group('朗读打卡页 × 萌宠浮层', () {
    testWidgets('记录保存后浮层从屏幕边缘爬出，念鼓励台词；初始无记录不出现',
        (tester) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      registerStudent();
      final pet = (await tester.runAsync(registerPet))!;
      final spoken = <(String, String)>[];
      var stops = 0;
      PetSpeech.speakForTest = (text, voice) async => spoken.add((text, voice));
      PetSpeech.stopForTest = () async => stops++;
      addTearDown(() {
        PetSpeech.speakForTest = null;
        PetSpeech.stopForTest = null;
      });

      final rec = _FakeRecorder();
      final c = Get.put(ReadAloudController(
        recorderFactory: () => rec,
        pathProvider: () async => 'C:/tmp/ra_missing.m4a',
      ));

      await tester.pumpWidget(GetMaterialApp(home: const ReadAloudPage()));
      await tester.pump();
      expect(find.byType(PetCheckInEmerge), findsNothing,
          reason: '还没完成打卡，不出现萌宠浮层');
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing);

      // 模拟 stop() 成功后的两步副作用（stop 链路本身由上一组验证）。
      publishReadAloudCheckInEvent(logId: 'ra_ui_1');
      c.lastSavedPoints.value = 5;
      c.lastSavedLogId.value = 'ra_ui_1';
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();

      expect(find.byType(PetCheckInEmerge), findsOneWidget);
      expect(find.byKey(kPetEmergeOverlayKey), findsOneWidget);
      final line = pet.bubbleText.value;
      final bubbleText = tester.widget<Text>(find.descendant(
        of: find.byKey(kPetEmergeOverlayKey),
        matching: find.text(line),
      ));
      expect(bubbleText.style?.fontFamily, PetTheme.bubbleFont,
          reason: '萌宠说的话要用俏皮的萌宠字体');
      expect(pet.bubbleTone.value, PetCheckinTone.praise);
      expect(spoken, [(line, 'zh-CN-XiaoyiNeural')],
          reason: '用当前宠物自己的音色念鼓励台词');
      expect(find.text('积分 +5 · 鱼干 0'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '小屏不得溢出');

      await tester.tap(find.byTooltip('关闭萌宠弹层'));
      await tester.pump();
      expect(find.byKey(kPetEmergeOverlayKey), findsNothing);
      expect(stops, greaterThanOrEqualTo(1), reason: '关闭浮层要停掉配音');
      await tester.pump(const Duration(seconds: 2));
    });
  });
}

class _FakeRecorder implements ReadAloudRecorder {
  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(String path) async {}

  @override
  Future<String?> stop() async => 'C:/tmp/ra_fake.m4a';

  @override
  Future<void> cancel() async {}

  @override
  Future<void> dispose() async {}
}

class _FakePetRepo implements PetRepository {
  PetState? state;
  final List<PetLedgerEntry> entries = [];

  @override
  Future<PetState?> queryPetState(String studentId, {String? petId}) async {
    if (state == null || state!.studentId != studentId) return null;
    if (petId != null && state!.petId != petId) return null;
    return state;
  }

  @override
  Future<List<PetState>> queryAllPetStates(String studentId) async =>
      (state != null && state!.studentId == studentId)
          ? <PetState>[state!]
          : const <PetState>[];

  @override
  Future<void> savePetState(PetState value) async {
    state = value;
  }

  @override
  Future<List<PetLedgerEntry>> queryPetLedger(String studentId) async =>
      List<PetLedgerEntry>.of(entries);

  @override
  Future<bool> insertPetLedger(PetLedgerEntry entry) async {
    if (entries.any((e) => e.id == entry.id)) return false;
    entries.add(entry);
    return true;
  }

  @override
  Future<void> replacePetData(String studentId, List<PetState> states,
      List<PetLedgerEntry> ledger) async {
    state = states.isEmpty ? null : states.first;
    entries
      ..clear()
      ..addAll(ledger);
  }
}

class _EmptyPointRepo implements PointRepository {
  @override
  Future<List<PointLedgerEntry>> queryPointLedger(String studentId) async =>
      const <PointLedgerEntry>[];

  @override
  Future<List<PointRule>> queryPointRules(String studentId) async =>
      const <PointRule>[];

  @override
  Future<void> upsertPointRule(PointRule rule) async {}

  @override
  Future<List<PointBehavior>> queryPointBehaviors(String studentId) async =>
      const <PointBehavior>[];

  @override
  Future<void> upsertPointBehavior(PointBehavior behavior) async {}

  @override
  Future<void> deletePointBehavior(String studentId, String id) async {}

  @override
  Future<PointLedgerEntry?> findActivePointEntry({
    required String studentId,
    required String idempotencyKey,
  }) async =>
      null;

  @override
  Future<bool> insertPointLedger(PointLedgerEntry entry) async => true;

  @override
  Future<void> markPointEntryReversed(String id, DateTime reversedAt) async {}
}
