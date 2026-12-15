import 'dart:io';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/pages/shared/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/db_test_helper.dart';

/// 「朗读设置」的**入口**在设置页，不在讲解页。
///
/// 为什么这条要单独一个文件：入口本身是一个 `TtsSettingsTile`，
/// 它能渲染、能弹面板，**都不代表设置页真的用了它**。[B38] 那次栽的就是
/// 这个 —— 机制建好了、也有测试，但调用点一处没接上，界面上什么都不会
/// 发生。所以判据必须从**设置页**点进去。
///
/// 入口从资料页搬到设置页之后，这一页不再在 `initState` 里拉档案与积分，
/// 真库只剩下一个用途：把「这一页不读库」这条事实本身钉住（见
/// [setUpAll] 里的说明）。
///
/// 测试进程里没有 Android，真正的音色枚举走不到；这里只验
/// 「入口存在 + 点开能说话」，音色列表本身仍由 `tts_settings_test.dart`
/// 用 mock 通道锁住。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const catalogName = 'cn.easylearn.app/tts-catalog';
  const speechName = 'cn.easylearn.app/tts';

  Directory? tempDir;

  setUpAll(() async {
    // `SettingsPage` 没有 `initState`、不 `Get.put` 任何控制器，
    // 这一页本身**不读库** —— 所以严格说这里的真库已经没有服务对象了。
    // 仍然留着，是因为「这一页不读库」正是它与资料页的关键差异：
    // 哪天它又长出查库的分支，这条用例会当场撞上 `database_closed`
    // 而不是安静地渲染出一张空卡。库在整个文件期间保持打开。
    tempDir = await setUpTestDatabase();
  });

  tearDownAll(() async {
    final dir = tempDir;
    if (dir != null) await tearDownTestDatabase(dir);
  });

  setUp(() {
    Get.testMode = true;
    Get.put(AuthController()).currentUser.value = UserModel(
      id: 'stu_001',
      name: '小明',
      phone: '13800000001',
      role: 'student',
      avatar: '',
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(catalogName), (
          call,
        ) async {
          switch (call.method) {
            case 'status':
              return <String, Object?>{
                'ready': true,
                'engine': '',
                'voice': 'zh-cn-x-ccc-local',
                'rate': 0.95,
              };
            case 'engines':
              return <Object?>[
                <String, Object?>{
                  'name': 'com.google.android.tts',
                  'label': 'Google 语音服务',
                  'isDefault': true,
                },
              ];
            case 'voices':
              return <Object?>[
                <String, Object?>{
                  'name': 'zh-cn-x-ccc-local',
                  'quality': 400,
                  'network': false,
                  'locale': 'zh_CN',
                },
              ];
            default:
              return null;
          }
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(speechName),
          (call) async => null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(catalogName), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(speechName), null);
    Get.reset();
  });

  testWidgets('设置页上有「朗读设置」，点开就是朗读面板', (tester) async {
    // 设置页正文比资料页短得多，但 `TtsSettingsTile` 仍排在退出登录卡与
    // 「账号与安全」卡**后面**（见 `settings_page.dart` 里 children 的顺序），
    // 默认 800×600 的视口装不下三张卡 —— 不撑高的话它压根不构建
    // （`ListView` 懒构建），滚过去才看得见。
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // ⚠️ 这里用裸 `MaterialApp`，**不套** `GetMaterialApp`：这一页没有路由
    // 跳转，点「朗读设置」走的是 `showModalBottomSheet`，不依赖路由表。
    // 身份靠 `setUp` 里 `Get.put(AuthController())` 预先注入 —— 页面用
    // `Get.isRegistered` 守卫，没有它就整棵树的账号信息都是空的，
    // 而那种情况下 `TtsSettingsTile` 依然会渲染（它不在 `user != null`
    // 分支里），判据不会红，只是悄悄失去了意义。
    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    await tester.pumpAndSettle();

    final entry = find.text('朗读设置');
    await tester.scrollUntilVisible(
      entry,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(entry, findsOneWidget, reason: '朗读设置的入口应该在设置页里');
    expect(find.textContaining('设一次就记住'), findsOneWidget);

    await tester.tap(entry);
    await tester.pumpAndSettle();

    // 打开的是同一块面板：引擎真的列出来了，不是转圈或空壳。
    expect(find.text('语音引擎'), findsOneWidget);
    expect(find.text('Google 语音服务'), findsOneWidget);

    // sqflite 的事务锁会挂一颗 10 秒的定时器，`pumpAndSettle` 不推进假时钟；
    // 放着不管会在收尾时报「A Timer is still pending」，那条跟被测行为无关。
    await tester.pump(const Duration(seconds: 11));
  });
}
