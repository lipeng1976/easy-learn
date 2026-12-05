import 'dart:io';

import 'package:easy_learn_app/controllers/update_controller.dart';
import 'package:easy_learn_app/services/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 「正式才自动提示、测试不提示」的判据。
///
/// `shouldPromptStable` 是启动弹窗的**唯一**开关，纯函数，所以这里能直接把
/// 每条分支钉住；`main.dart` / 构建脚本那两条静态判据补上「接线没被改回去」。
UpdateInfo _info(int code, String name, {String fileName = 'update.apk'}) => UpdateInfo(
      versionCode: code,
      versionName: name,
      changelog: '',
      fileName: fileName,
      size: 1024,
      sha256: 'a' * 64,
      publishedAt: '',
    );

bool _prompt(
  UpdateInfo latest, {
  int currentCode = 100,
  String currentName = '1.0.0+100',
  UpdateChannel installed = UpdateChannel.stable,
}) =>
    UpdateController.shouldPromptStable(
      latest,
      currentCode: currentCode,
      currentName: currentName,
      installedChannel: installed,
    );

void main() {
  test('正式清单版本更高 → 提示（正式包 / 测试包都提示）', () {
    final latest = _info(101, '1.0.0+101');
    expect(_prompt(latest), isTrue);
    expect(_prompt(latest, installed: UpdateChannel.beta), isTrue);
  });

  test('正式清单版本更低 → 不提示（Android 会拒绝降级覆盖安装）', () {
    expect(_prompt(_info(99, '1.0.0+99'), installed: UpdateChannel.beta), isFalse);
  });

  test('版本相同 + 装的是正式包 → 不提示', () {
    expect(_prompt(_info(100, '1.0.0+100')), isFalse);
  });

  test('★ 版本相同 + 装的是测试包 + 清单指向另一份包 → 提示装回正式版', () {
    expect(
      _prompt(_info(100, '1.0.0+101'), installed: UpdateChannel.beta),
      isTrue,
    );
  });

  test('★ 版本相同 + 清单指向的正是手上这个包 → 不提示（防反复弹窗）', () {
    expect(
      _prompt(_info(100, '1.0.0+100'), installed: UpdateChannel.beta),
      isFalse,
      reason: '版本码撞车 / 清单被手工改过时，不能每次启动都弹一次',
    );
  });

  test('清单文件名不安全 → 一律不提示', () {
    expect(
      _prompt(_info(101, '1.0.0+101', fileName: '../evil.apk')),
      isFalse,
    );
  });

  test('★ 启动检查只走正式通道（main.dart 接线静态判据）', () {
    // ⚠️ 只扫**代码行**：注释里写「测试通道 /app/beta/* 永不在这里出现」
    //    是给人看的说明，把它算进去会让判据误报（已经踩过一次）。
    final code = File('lib/main.dart')
        .readAsStringSync()
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    expect(code.contains('/app/beta/'), isFalse, reason: '启动不能查测试端点');
    expect(code.contains('UpdateChannel.beta'), isFalse);
    expect(code.contains('Get.put(UpdateController())'), isTrue,
        reason: '默认实例 = 正式通道');
    expect(code.contains('shouldPromptStable'), isTrue);
  });

  test('★ 构建脚本默认发测试包，--stable 才发正式版', () {
    final script = File('../scripts/tools/build-local-apk.mjs').readAsStringSync();
    // 「打正式版」必须是显式开关：默认构建只允许写测试清单。
    expect(script.contains("hasFlag('--stable')"), isTrue,
        reason: '没有 --stable 就没有正式发布入口');
    expect(
      script.contains(
        "const manifestFile = stableChannel ? 'manifest.json' : 'manifest-beta.json';",
      ),
      isTrue,
      reason: '默认只能写 manifest-beta.json',
    );
    // 版本名：测试包带 -beta，正式包不带（客户端和人都要能一眼分辨）。
    expect(script.contains(r'${baseVersion}-beta+${stamp}'), isTrue,
        reason: '测试包版本名必须是 1.0.0-beta+时间戳');
    expect(script.contains(r'`${baseVersion}+${stamp}`'), isTrue,
        reason: '正式包版本名不能带 -beta');
    // 通道标记必须跟着开关走；硬编码 beta 会让正式包也被当成测试包。
    expect(script.contains('APP_UPDATE_CHANNEL=beta'), isFalse,
        reason: '通道标记不能写死');
  });
}
