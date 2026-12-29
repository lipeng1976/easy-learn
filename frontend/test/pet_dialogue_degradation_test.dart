import 'package:easy_learn_app/pet/data/dialogue_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// §9.1 反向隔离的降级契约：台词库资产缺失时 load() 不崩、池子为空，
/// pick/byId/hasId 全部回落（'……' / false）—— 业务侧不受任何影响。
///
/// ## 为什么必须独立成文件
///
/// `rootBundle` 是 `CachingAssetBundle`：load() 成功过的 key 会被缓存，
/// 之后通道调用根本不再发生。因此「用 flutter/assets 通道 mock 模拟资产
/// 不存在」的做法，只在**该 key 从未被加载过**的进程里才生效。
///
/// `pet_event_wiring_test.dart` 里有多个用例先 `load()` 成功（真实资产已
/// 登记进 pubspec），缓存一旦填上，通道 mock 就被绕过 —— 所以降级用例
/// 单独放这里：独立测试文件 = 独立 isolate = 空缓存，mock 才真正生效。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('资产读不到时（通道 mock 返回 null）load 不崩，pick/byId 全部回落省略号', () async {
    // 任务 #39 之前 pubspec 未登记资产，rootBundle 抛错 → load() 走 catch
    // → 池子清空。资产登记后这条路径在真实环境里测不到了，但「load 失败
    // 不崩 + 池子空 = 下游全部走 '……'」仍是 §9.1 反向隔离的契约。
    //
    // PlatformAssetBundle.load 对通道返回 null 会抛 FlutterError，
    // load() 内部 catch 吞掉 → 池子保持为空。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async => null);
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null));

    final repo = DialogueRepository();
    await repo.load(); // 不抛错：load 内部 catch 一切
    expect(repo.isLoaded, isFalse, reason: '池子空 = 降级成立');
    expect(repo.pick('checkin', const {}, trigger: 'checkin_result'), '……');
    expect(repo.byId('checkin_win_1', const {}), '……');
    expect(repo.hasId('checkin_win_1'), isFalse);
  });
}