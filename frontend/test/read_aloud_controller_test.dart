import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/read_aloud_controller.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/student/read_aloud_page.dart';
import 'package:easy_learn_app/services/read_aloud_recorder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 朗读录音的**失败路径**判据。
///
/// 为什么单独写这一组：录音这条链上的坑，几乎全在"出错"那一半 ——
/// 权限被拒、权限问不出来、`start()` 抛、`stop()` 抛。它们在正常测试里
/// 全都不出现（平台通道在测试环境里根本不存在），跑到真机上才变成
/// "按钮点了没反应"或者"卡在录音中"。所以这里用假录音器把这几种情况
/// 逐个重演一遍。
class _FakeRecorder implements ReadAloudRecorder {
  _FakeRecorder({
    this.permission = true,
    this.permissionError,
    this.startError,
    this.stopError,
    this.stopPath = 'C:/tmp/ra_fake.m4a',
  });

  bool permission;
  Object? permissionError;
  Object? startError;
  Object? stopError;
  String? stopPath;

  int startCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;

  @override
  Future<bool> hasPermission() async {
    if (permissionError != null) throw permissionError!;
    return permission;
  }

  @override
  Future<void> start(String path) async {
    startCalls++;
    if (startError != null) throw startError!;
  }

  @override
  Future<String?> stop() async {
    stopCalls++;
    if (stopError != null) throw stopError!;
    return stopPath;
  }

  @override
  Future<void> cancel() async => cancelCalls++;

  @override
  Future<void> dispose() async {}
}

void main() {
  setUp(() {
    // 没有学生身份时 `start()` 会直接退出，压根走不到权限那一步。
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_001',
      name: '林小宇',
      phone: '13800000001',
      role: 'student',
      avatar: '🧒',
    );
  });

  tearDown(Get.reset);

  ReadAloudController build(_FakeRecorder rec, {String? path = 'C:/tmp/ra_fake.m4a'}) {
    return Get.put(ReadAloudController(
      recorderFactory: () => rec,
      pathProvider: () async => path,
    ));
  }

  group('开始录音的失败路径', () {
    test('权限被拒：不碰硬件、不进入录音态、给出可照做的提示', () async {
      final rec = _FakeRecorder(permission: false);
      final c = build(rec);

      await c.start();

      expect(rec.startCalls, 0, reason: '没权限还去调 start，只会换来一个平台异常');
      expect(c.recording.value, isFalse);
      expect(c.error.value, contains('麦克风权限'));
    });

    test('权限问不出来（通道抛错）：不抛出、不沉默', () async {
      final rec = _FakeRecorder(permissionError: StateError('channel boom'));
      final c = build(rec);

      // 页面是 `await c.start()`，没有 catch —— 这里抛出去就是"点了没反应"。
      await expectLater(c.start(), completes);

      expect(c.recording.value, isFalse);
      expect(rec.startCalls, 0);
      expect(c.error.value, contains('读不到麦克风权限状态'));
    });

    test('拿不到落盘路径（网页版）：明确说不支持，不启动录音', () async {
      final rec = _FakeRecorder();
      final c = build(rec, path: null);

      await c.start();

      expect(rec.startCalls, 0);
      expect(c.recording.value, isFalse);
      expect(c.error.value, contains('网页版不支持录音'));
    });

    test('start 抛错：状态回到未录音、计时不再走', () async {
      final rec = _FakeRecorder(startError: StateError('device busy'));
      final c = build(rec);

      await c.start();

      expect(c.recording.value, isFalse);
      expect(c.error.value, contains('无法启动录音'));

      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(c.elapsedSec.value, 0, reason: '启动失败还留着计时器，秒数会自己往上涨');
    });
  });

  group('停止录音的失败路径', () {
    test('stop 抛错：不卡在"录音中"，硬件被放开', () async {
      final rec = _FakeRecorder(stopError: StateError('device lost'));
      final c = build(rec);
      await c.start();
      expect(c.recording.value, isTrue);

      final saved = await c.stop();

      expect(saved, isFalse);
      // 旧的写法这里停在 true：按钮一直显示"停止并打卡"，麦克风实际已经没了。
      expect(c.recording.value, isFalse);
      expect(c.busy.value, isFalse);
      expect(c.error.value, contains('停止录音失败'));
      expect(rec.cancelCalls, 1, reason: '停不下来也要让它放手，否则麦克风一直被占着');

      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(c.elapsedSec.value, 0);
    });

    test('stop 没给路径：说的是"没拿到文件"，不是"时长不足"', () async {
      final rec = _FakeRecorder(stopPath: null);
      final c = build(rec);
      await c.start();

      final saved = await c.stop();

      expect(saved, isFalse);
      expect(c.recording.value, isFalse);
      expect(c.error.value, contains('没有拿到录音文件'));
    });
  });

  group('离开页面', () {
    test('cancel：停硬件、丢文件、不写记录', () async {
      final rec = _FakeRecorder();
      final c = build(rec);
      await c.start();

      await c.cancel();

      expect(c.recording.value, isFalse);
      expect(rec.cancelCalls, 1);
      expect(c.error.value, isEmpty, reason: '主动放弃不该在界面上留一条红字');
      expect(c.logs, isEmpty);
    });

    test('没在录音时 cancel 是空操作（不会白弹一次硬件调用）', () async {
      final rec = _FakeRecorder();
      final c = build(rec);

      await c.cancel();

      expect(rec.cancelCalls, 0);
    });
  });

  group('录音中返回', () {
    testWidgets('弹确认框；选「放弃并离开」后录音停掉', (tester) async {
      final rec = _FakeRecorder();
      final c = build(rec);
      await c.start();
      expect(c.recording.value, isTrue);

      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Get.to(() => const ReadAloudPage()),
              child: const Text('进入朗读'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('进入朗读'));
      await tester.pumpAndSettle();

      // 录音中的每一帧都会被计时器推着重建，pumpAndSettle 会一直等下去，
      // 所以这里只 pump 单帧。
      await tester.pump();

      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('正在录音'), findsOneWidget,
          reason: '录音中按返回必须拦下来问一句：丢掉的是孩子刚读的几分钟');

      await tester.tap(find.text('放弃并离开'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(c.recording.value, isFalse);
      expect(rec.cancelCalls, 1);
    });
  });
}
