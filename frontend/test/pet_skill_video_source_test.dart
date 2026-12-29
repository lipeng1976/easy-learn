/// 技能视频「存服务端 + 本机缓存 + 解锁后惰性下载」的判据。
///
/// ## 这个文件钉的是哪一层
///
/// 视频不再打进 APK（`frontend/assets/skills/` 已删，2026-12-27），
/// 于是「哪一招有视频」这件事的**唯一真值**变成了
/// [kSkillVideos] —— 一张纯静态常量表。播放层、缓存层、服务端三处都读它，
/// 它漂了就三处一起错，而且**没有一处会报错**。
///
/// 判据分工（三处，见 `pet_skill_video_source.dart` 文件头）：
///
/// | 文件 | 钉什么 |
/// |---|---|
/// | `test/pet_skill_video_source_test.dart`（本文件） | 清单内部一致性 + 缓存/取字节的**行为** |
/// | `backend/data-service/test/pet.test.js` | 服务端 `SKILL_VIDEOS` ↔ 本清单逐字对齐 |
/// | `test/pet_page_widget_test.dart` | 播放层真的按它取文件、三档占位文案 |
///
/// ## 为什么「文案」不在这里钉
///
/// 三档文案（「视频待导入」/「视频还没上传」/「视频暂时播放不了」）是
/// `skills_page.dart` 的 `_PlaceholderPlayer` 画的，要 `testWidgets` 才看得见 ——
/// 那三条判据在 `pet_page_widget_test.dart`。本文件只钉**它依赖的事实**：
/// 清单里有没有这一招、取字节失败时抛出的是哪一档
/// （[PetSkillVideoUnavailable.notOnServer]）。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:easy_learn_app/pet/data/pet_catalog_store.dart';
import 'package:easy_learn_app/pet/data/pet_cloud_sync.dart';
import 'package:easy_learn_app/pet/data/pet_defs.dart';
import 'package:easy_learn_app/pet/data/pet_skill_video_source.dart';
import 'package:easy_learn_app/pet/data/skills.dart';
import 'package:easy_learn_app/pet/domain/pet_controller.dart';
import 'package:easy_learn_app/pet/services/pet_skill_video_cache.dart';
import 'package:easy_learn_app/pet/services/pet_skill_video_loader.dart';
import 'package:easy_learn_app/services/data_api_client.dart' show DataApiException;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

/// 技能视频「存服务端 + 本机缓存 + 解锁后惰性下载」的判据。
///
/// ## 这个文件钉的是哪一层
///
/// 视频不再打进 APK（`frontend/assets/skills/` 已删，2026-12-27），
/// 于是「哪一招有视频」这件事的**唯一真值**变成了
/// [kSkillVideos] —— 一张纯静态常量表。播放层、缓存层、服务端三处都读它，
/// 它漂了就三处一起错，而且**没有一处会报错**。
///
/// 判据分工（三处，见 `pet_skill_video_source.dart` 文件头）：
///
/// | 文件 | 钉什么 |
/// |---|---|
/// | `test/pet_skill_video_source_test.dart`（本文件） | 清单内部一致性 + 缓存/取字节的**行为** |
/// | `backend/data-service/test/pet.test.js` | 服务端 `SKILL_VIDEOS` ↔ 本清单逐字对齐 |
/// | `test/pet_page_widget_test.dart` | 播放层真的按它取文件、三档占位文案 |
///
/// ## 为什么「文案」不在这里钉
///
/// 三档文案（「视频待导入」/「视频还没上传」/「视频暂时播放不了」）是
/// `skills_page.dart` 的 `_PlaceholderPlayer` 画的，要 `testWidgets` 才看得见 ——
/// 那三条判据在 `pet_page_widget_test.dart`。本文件只钉**它依赖的事实**：
/// 清单里有没有这一招、取字节失败时抛出的是哪一档
/// （[PetSkillVideoUnavailable.notOnServer]）。

/// 一段假视频字节。
///
/// ⚠️ 必须 ≥1024 字节：[PetSkillVideoCache] 把小于 1024 字节的副本当缺失
/// （几百字节的 mp4 播出来是杂音，比「没有」更难排查）。
/// 判据要测「存进去」，就得给一份真的能被存进去的字节。
Uint8List fakeVideo({int size = 4096, int seed = 7}) =>
    Uint8List.fromList(List<int>.filled(size, seed));

// =======================================================================
// 假云端接口
// =======================================================================

/// [PetCloudApi] 的假件：只关心视频那三个方法，另外三个用不到。
///
/// 与 `pet_cloud_sync_test.dart` 的 `_FakeCloudApi` 刻意不同构：那个假件给
/// 视频三条抛 `UnimplementedError`（它钉的是状态同步），这个假件**必须**让
/// 三条都能跑通 —— 否则 `implements` 一补全就把「缓存命中不下载」钉成假绿。
class _FakePetCloudApi implements PetCloudApi {
  /// 每一招的字节；[failures] 里的招改为抛错。
  final Map<int, Uint8List> videos;
  final Map<int, Object> failures;

  /// 直读签名的结果：null = 这条路不存在（`IMAGE_DRIVER=fs`）。
  final Map<int, ({String url, Map<String, String> headers})?> signed;

  final calls = <String>[];

  /// 收到的诊断上报：`stage → reason`（最新一条覆盖）。
  final reports = <String, String>{};

  _FakePetCloudApi({
    Map<int, Uint8List>? videos,
    Map<int, Object>? failures,
    Map<int, ({String url, Map<String, String> headers})?>? signed,
  })  : videos = videos ?? const {},
        failures = failures ?? const {},
        signed = signed ?? const {};

  void _record(String what) => calls.add(what);

  @override
  Future<Map<String, dynamic>> fetchSync(String studentId) =>
      throw UnimplementedError('本判据不走状态同步');

  @override
  Future<void> putState(Map<String, dynamic> body) =>
      throw UnimplementedError('本判据不走状态同步');

  @override
  Future<void> putLedger(Map<String, dynamic> body) =>
      throw UnimplementedError('本判据不走状态同步');

  @override
  Future<List<PetSkillVideoSource>> listSkillVideos(String studentId) async {
    _record('list');
    return kSkillVideos;
  }

  @override
  Future<({String url, Map<String, String> headers})?> signSkillVideo(
      String studentId, int skillId) async {
    _record('sign:$skillId');
    final failure = failures[skillId];
    if (failure != null) throw failure;
    if (!signed.containsKey(skillId)) return null;
    return signed[skillId];
  }

  @override
  Future<Uint8List> downloadSkillVideo(String studentId, int skillId) async {
    _record('download:$skillId');
    final failure = failures[skillId];
    if (failure != null) throw failure;
    final bytes = videos[skillId];
    if (bytes == null) {
      // 与服务端 `readPetSkillVideoBytes` 那句 notFound 逐字一致：
      // 它没有 details，只能靠消息文本认（见 loader 的 `_isSkillVideoNotUploaded`）。
      throw DataApiException(
        code: 'not_found',
        message: '技能 $skillId 的视频还没上传',
        status: 404,
      );
    }
    return bytes;
  }

  @override
  Future<void> reportSkillVideoDiagnostic({
    required String studentId,
    required int skillId,
    required String stage,
    required String reason,
  }) async {
    _record('report:$stage:$skillId');
    reports[stage] = '$studentId|$reason';
  }
}

// =======================================================================
// 假控制器
// =======================================================================

/// 假视频控制器。
///
/// ## ⚠️ 为什么必须覆盖 `initialize`
///
/// 真 `initialize()` 在 `flutter test` 里没有可用的平台实现：
/// 没建 binding 时它直接抛「Binding has not yet been initialized」，
/// 建了 binding 则卡在等一个永远不来的 `initialized` 事件上。
/// 两种情况 [PetSkillVideoLoader.load] 都拿不到控制器，只回 null。
///
/// 而**「流程没走到构造」也返回 null** —— 两种失败长得一模一样。
/// 本文件恰恰有一条用例故意让 `save` 写不进去（`_loadViaBytes` 这时
/// 传给构造接缝的 path 是空串），若假件跟着真 `initialize()` 一起炸，
/// 「存不进去 ≠ 播不了」就永远分不清是真播不了还是假件自己坏了。
///
/// 覆盖掉 `initialize` 之后：构造成功就必然返回一个控制器并有 `inits == 1`，
/// 返回 null 只可能是流程没走到构造（清单没登记 / 没身份 / 取字节失败）。
/// 这正是 `pet_page_widget_test.dart` 那个假件的写法，两边保持一致。
class _FakeVideoController extends VideoPlayerController {
  // ignore: use_super_parameters —— 父类命名构造无法用 super 形参转发
  _FakeVideoController(String dataSource) : super.asset(dataSource);

  /// 被初始化了几次。用来分辨「构造接缝被调到了」与「根本没走到构造」。
  int inits = 0;

  /// 模拟真机播放器打不开文件 / 解码失败。
  bool failInit = false;

  /// 前 N 次 initialize 失败，之后成功 —— 模拟冷启动偶发解码失败。
  int failTimes = 0;

  /// 是否已被 dispose（用来钉「重试前先释放旧实例」）。
  bool disposed = false;

  @override
  Future<void> initialize() async {
    inits++;
    if (failInit || failTimes > 0) {
      if (failTimes > 0) failTimes--;
      throw StateError('player could not open file');
    }
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    // 从不调真 `initialize()` ⇒ 父类的 `_creatingCompleter` 仍是 null，
    // `super.dispose()` 会跳过平台通道那一段，只走 ChangeNotifier 的收尾。
    await super.dispose();
  }
}

// =======================================================================
// 脚手架
// =======================================================================

/// 每个用例一套隔离目录 + 一个清空过的取字节入口。
class _Env {
  _Env() {
    root = Directory.systemTemp.createTempSync('pet_skill_video_test_');
  }

  late Directory root;

  PetSkillVideoCache cache() => PetSkillVideoCache(rootDir: () async => root);

  void dispose() {
    // 缓存命中会 fire-and-forget 地刷新 meta.json，Windows 上偶尔还有句柄没放。
    // 删不掉不影响判据 —— 别让它把「断言通过」读成「测试失败」。
    try {
      if (root.existsSync()) root.deleteSync(recursive: true);
    } on FileSystemException {
      // 忽略：临时目录由系统回收
    }
  }
}

/// 建一个取字节入口。[onController] 记录「哪一个来源被建成了控制器」。
PetSkillVideoLoader _loaderFor(
  _Env env, {
  required _FakePetCloudApi api,
  String studentId = 'stu_001',
  required void Function(String source) onController,
}) {
  final loader = PetSkillVideoLoader(
    studentId: () => studentId,
    cloud: () => api,
    cache: env.cache(),
  );
  loader.fileControllerBuilder = (fileName, path) {
    onController('file');
    return _FakeVideoController(path);
  };
  loader.networkControllerBuilder = (uri, headers) {
    onController('network');
    return _FakeVideoController(uri.toString());
  };
  return loader;
}

void main() {
  late _Env env;

  setUp(() {
    env = _Env();
    PetCatalogStore.debugCatalogLoader = null;
    PetCatalogStore.debugVideoListLoader = null;
    PetCatalogStore.I.reset();
  });
  tearDown(() {
    env.dispose();
    PetCatalogStore.debugCatalogLoader = null;
    PetCatalogStore.debugVideoListLoader = null;
    PetCatalogStore.I.reset();
  });

  // ── A. 清单内部一致性 ────────────────────────────────────────────────
  //
  // 这一段不碰网络、不碰磁盘：只钉「这张表本身自不自洽」。
  // 它与 `test/pet.test.js` 那条对齐判据是**互补**的 —— 那条钉两边一致，
  // 这条钉清单自己没写歪（id 重复 / petId 拼错 / 文件名不合规）。

  group('技能视频清单：内部一致性', () {
    test('必杀技必须鱼干兑换，不能临时放开直接播放', () {
      expect(PetController.kAllSkillsUnlocked, isFalse,
          reason: '恢复后台规则：100 鱼干兑换一个必杀技，不再全部放开');
    });

    test('skillId 唯一、按升序登记，且每一招都在 skills 清单里', () {
      final ids = kSkillVideos.map((one) => one.skillId).toList();
      expect(ids.toSet().length, ids.length, reason: '同一招不该登记两段视频');
      final sorted = [...ids]..sort();
      expect(ids, sorted, reason: '清单按 skillId 升序（服务端同样升序）');
      for (final id in ids) {
        expect(skillDefById(id), isNotNull, reason: '技能 $id 不该是幽灵 id');
      }
    });

    test('每一招的 petId 与技能定义一致（不能挂到别的宠物名下）', () {
      for (final one in kSkillVideos) {
        final def = skillDefById(one.skillId)!;
        expect(one.petId, def.petId,
            reason: '技能 ${one.skillId}「${def.name}」的归属宠物漂了');
      }
    });

    test('petId 必须在 petDefs 里（否则播放层拿到一只不存在的宠物）', () {
      final petIds = kSkillVideos.map((one) => one.petId).toSet();
      expect(petIds, isNotEmpty);
      for (final pid in petIds) {
        expect(petDefById(pid), isNotNull, reason: '清单里的宠物「$pid」没有定义');
      }
    });

    test('fileName 是素材用的 ASCII 名，且互不重名', () {
      final names = <String>[];
      for (final one in kSkillVideos) {
        expect(one.fileName, matches(r'^skill_[a-z_]+\.mp4$'),
            reason: '技能 ${one.skillId} 的文件名不合规');
        names.add(one.fileName);
      }
      expect(names.toSet().length, names.length,
          reason: '重名会让本机缓存互相覆盖（缓存名 = skillId-fileName）');
    });

    test('全局招（1/2/3/6）没有登记视频 —— 播放层据此显示「视频待导入」', () {
      for (final id in [1, 2, 3, 6]) {
        expect(skillVideoSource(id), isNull, reason: '技能 $id 不该有视频');
        expect(hasSkillVideo(id), isFalse);
      }
      // 负对照：登记过的招必须查得到，否则上一条可能只是「全都查不到」的假绿。
      expect(hasSkillVideo(4), isTrue);
      expect(skillVideoSource(4)!.fileName, 'skill_ice_barrier.mp4');
    });

    test('查不到的 id 返回 null，不抛、不返回空对象', () {
      expect(skillVideoSource(0), isNull);
      expect(skillVideoSource(99), isNull);
      expect(skillVideoSource(-1), isNull);
      expect(hasSkillVideo(0), isFalse);
    });
  });

  // ── B. 本机缓存 ──────────────────────────────────────────────────────

  group('技能视频本机缓存', () {
    test('缓存文件名 = skillId + 素材名：与 12:30 入库版本逐字节一致、可直接命中', () {
      final cache = PetSkillVideoCache();
      expect(cache.fileNameFor(10, 'skill_ice_fox_shadow.mp4'),
          '10-skill_ice_fox_shadow.mp4');
    });

    test('存进去就能取回，字节与文件名都对得上', () async {
      final cache = env.cache();
      final bytes = fakeVideo();
      final saved = await cache.save(4, 'skill_ice_barrier.mp4', bytes);

      expect(saved, isNotNull, reason: '4096 字节能存进去');
      expect(saved!.path, endsWith('4-skill_ice_barrier.mp4'),
          reason: '缓存名 = 版本前缀 + skillId + 素材名');
      expect(await saved.length(), bytes.length);
      expect(await saved.readAsBytes(), bytes);

      final found = await cache.find(4, 'skill_ice_barrier.mp4');
      expect(found, isNotNull);
      expect(await found!.length(), bytes.length);
    });

    test('没存过的一律返 null —— 不能假命中', () async {
      final cache = env.cache();
      expect(await cache.find(5, 'skill_frost_pierce.mp4'), isNull);
    });

    test('小于 1024 字节的残片当缺失：find 判不到，save 也不存', () async {
      final cache = env.cache();
      // 直接摆一个 512 字节的文件（模拟上次写一半被杀）。
      final dir = Directory(env.root.path);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final xPath = '${dir.path}/${cache.fileNameFor(6, 'skill_x.mp4')}';
      File(xPath).writeAsBytesSync(List<int>.filled(512, 3));

      expect(await cache.find(6, 'skill_x.mp4'), isNull,
          reason: '几百字节的 mp4 播出来是杂音，比「没有」更难排查');
      // 判掉之后残片不该继续占空间。
      expect(File(xPath).existsSync(), isFalse);

      expect(await cache.save(7, 'skill_y.mp4', List<int>.filled(512, 4)), isNull,
          reason: 'save 同样不存残片');
      expect(File('${dir.path}/${cache.fileNameFor(7, 'skill_y.mp4')}').existsSync(),
          isFalse);
    });

    test('落盘不留 .part 残片', () async {
      final cache = env.cache();
      await cache.save(4, 'skill_ice_barrier.mp4', fakeVideo());

      final parts = env.root
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.part'))
          .toList();
      expect(parts, isEmpty, reason: '先写 .part 再改名，中途被杀不该留下「看起来完整」的短文件');
    });

    test('超限按最久未用淘汰，删的是整段（视频文件与 meta 一起走）', () async {
      // 上限 12KB、留 6KB，每段 4KB ⇒ 存 3 段必触发淘汰。
      final cache = PetSkillVideoCache(
        rootDir: () async => env.root,
        limitBytes: 12 * 1024,
        keepBytes: 6 * 1024,
      );
      for (final id in [4, 5, 7]) {
        await cache.save(id, 'skill_v$id.mp4', fakeVideo(seed: id));
      }

      final info = await cache.info();
      // 每段 4KB、留 6KB ⇒ 淘汰到只剩 1 段，不能超也不能删光。
      // 旧实现把 meta 的 ~80B 当整段字节计数，live 减不动 ⇒ 3 段全删光，
      // 缓存每次写完即失效（真机每播一招都重新联网）。这条钉住那个静默 bug。
      expect(info.count, 1);
      expect(info.bytes, lessThanOrEqualTo(6 * 1024));

      // 淘汰删的是**整段**：视频文件与它的 meta 一起走，不留孤儿 meta
      // （孤儿 meta 会让 `info().count` 比实际段数多一，「缓存了几段」就说不清）。
      final orphans = env.root
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.meta.json'))
          .where((f) => !File(f.path.replaceAll('.meta.json', '')).existsSync())
          .toList();
      expect(orphans, isEmpty, reason: '删一项要把它的 meta 一起删掉');
    });

    test('目录读不出来当「没有」，不抛', () async {
      // 让缓存根目录指向一个**普通文件**：`Directory(file.path).exists()` 为
      // false、`create()` 抛 PathExistsException、`list()` 抛 FileSystemException
      // —— 三种失败路径都会被覆盖到，缓存必须全部吞掉。
      final blocker = File('${env.root.path}/blocker')..writeAsStringSync('x');
      final cache = PetSkillVideoCache(rootDir: () async => Directory(blocker.path));
      expect(cache.rootDir!().then((d) => d.exists()), completion(isFalse));
      expect(await cache.find(4, 'skill_ice_barrier.mp4'), isNull);
      expect(await cache.save(4, 'skill_ice_barrier.mp4', fakeVideo()), isNull);
      expect((await cache.info()).count, 0);
    });
  });

  // ── C. 取字节入口：缓存 → 直读 → 字节 ────────────────────────────────

  group('取字节入口', () {
    test('缓存命中：一个请求都不发，直接用本机文件', () async {
      final cache = env.cache();
      final bytes = fakeVideo();
      await cache.save(4, 'skill_ice_barrier.mp4', bytes);

      final api = _FakePetCloudApi(videos: {4: bytes});
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, onController: sources.add);

      final controller = await loader.load(4);

      expect(controller, isNotNull, reason: '缓存命中就该拿到控制器');
      expect(sources, ['file'], reason: '走的是本机文件，不是网络');
      expect(api.calls, isEmpty, reason: '命中缓存时连清单都不该拉');
    });

    test('缓存未命中：取字节 → 顺手写进本机 → 下一次播放零请求', () async {
      final api = _FakePetCloudApi(videos: {4: fakeVideo()});
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, onController: sources.add);

      final first = await loader.load(4);
      expect(first, isNotNull);
      expect(sources, ['file']);
      expect(api.calls, ['sign:4', 'download:4'],
          reason: '直读不可用（fs 部署）⇒ 退字节路径，且签一次');

      // 第二次：字节已经在本机了。
      sources.clear();
      api.calls.clear();
      final second = await loader.load(4);
      expect(second, isNotNull);
      expect(sources, ['file']);
      expect(api.calls, isEmpty,
          reason: '「本机没缓存就再下载」的反面：有了缓存就不该再联网');
    });

    test('签名可用时走直读，且**不落缓存**（字节是流式来的）', () async {
      final api = _FakePetCloudApi(
        videos: {4: fakeVideo()},
        signed: {
          4: (
            url: 'https://oss.example.com/pet_skills/x.mp4?sig=1',
            headers: const {'x-oss-signature': 'abc'}
          ),
        },
      );
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, onController: sources.add);

      final controller = await loader.load(4);

      expect(controller, isNotNull);
      expect(sources, ['network'], reason: '直读成功就不该再退字节路径');
      expect(api.calls, ['sign:4'], reason: '直读成功 ⇒ downloadSkillVideo 一次都不发');
      final cache = env.cache();
      expect(await cache.find(4, 'skill_ice_barrier.mp4'), isNull,
          reason: '流式来的字节没有一份完整的可存 —— 于是每一播都要重签一次');
    });

    test('服务端明确说「还没上传」⇒ 抛 notOnServer，播放层换文案', () async {
      final api = _FakePetCloudApi(); // 没有 4 号的字节
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, onController: sources.add);

      await expectLater(
        loader.load(4),
        throwsA(isA<PetSkillVideoUnavailable>()
            .having((e) => e.notOnServer, 'notOnServer', isTrue)
            .having((e) => e.skillId, 'skillId', 4)),
      );
      expect(sources, isEmpty, reason: '取不回来就别建控制器');
    });

    test('别的原因取不回来 ⇒ 返回 null（不是 notOnServer）', () async {
      // 网络抖动：既不是「还没上传」，也不该让播放层报「去翻上传脚本」。
      final api = _FakePetCloudApi(failures: {
        4: const DataApiException(
          code: 'network',
          message: '连接超时',
          status: 0,
          retryable: true,
        ),
      });
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, onController: sources.add);

      expect(await loader.load(4), isNull);
      expect(sources, isEmpty);
    });

    test('清单里没有这一招：连缓存都不查、一个请求都不发', () async {
      final cache = env.cache();
      // 先摆一份 2 号的本机文件：若实现「先查缓存」，它会命中并返回控制器。
      await cache.save(2, 'skill_furball.mp4', fakeVideo());

      final api = _FakePetCloudApi(videos: {2: fakeVideo()});
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, onController: sources.add);

      expect(await loader.load(2), isNull,
          reason: '没登记的招去问服务端只会拿到「技能 2 没有登记视频」（400），那不是故障');
      expect(sources, isEmpty);
      expect(api.calls, isEmpty);
    });

    test('没有学生身份：跳过取字节（没法定位这个孩子看得见哪些视频）', () async {
      final api = _FakePetCloudApi(videos: {4: fakeVideo()});
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, studentId: '', onController: sources.add);

      expect(await loader.load(4), isNull);
      expect(sources, isEmpty);
      expect(api.calls, isEmpty);
    });

    test('没有云端接口（纯本地模式）：降级，不抛', () async {
      final loader = PetSkillVideoLoader(
        studentId: () => 'stu_001',
        cloud: () => null,
        cache: env.cache(),
        controllerFactory: (path) => _FakeVideoController(path),
      );
      expect(await loader.load(4), isNull);
    });

    test('写不进本机不算错：这次照样能播，下次仍需联网', () async {
      // 缓存根目录指向一个普通文件：`_root()` 返回它，随后 `dir.exists()` 为
      // false、`dir.create()` 抛 PathExistsException —— save 必然走 catch
      // 返 null。此时 `_loadViaBytes` 给构造接缝的 path 是空串，但播放照样成立。
      final blocker = File('${env.root.path}/blocker')..writeAsStringSync('x');
      final api = _FakePetCloudApi(videos: {4: fakeVideo()});
      final sources = <String>[];
      String? seenPath;
      final loader = PetSkillVideoLoader(
        studentId: () => 'stu_001',
        cloud: () => api,
        cache: PetSkillVideoCache(rootDir: () async => Directory(blocker.path)),
      );
      loader.fileControllerBuilder = (fileName, path) {
        sources.add('file');
        seenPath = path;
        return _FakeVideoController(fileName);
      };

      final controller = await loader.load(4);
      expect(controller, isNotNull, reason: '存不进去 ≠ 播不了');
      expect(sources, ['file']);
      expect(seenPath, '', reason: 'save 失败 ⇒ 没有落盘路径，构造接缝收到空串');
      expect((controller as _FakeVideoController).inits, 1,
          reason: '控制器必须被 initialize 过一次才算拿回来了');
    });

    test('失败原因上报服务端：4 类失败各带 stage 与原文；成功 / 没上传不上报', () async {
      // ① 取字节失败（DataApiException）
      final apiApi = _FakePetCloudApi(failures: {
        4: const DataApiException(code: 'network', message: '连接超时', status: 0, retryable: true),
      });
      expect(await _loaderFor(env, api: apiApi, onController: (_) {}).load(4), isNull);
      expect(apiApi.reports['bytes_api'], 'stu_001|技能 4 取字节失败（network -）：连接超时');

      // ② 取字节失败（其他异常）
      final apiOther = _FakePetCloudApi(failures: {4: StateError('socket closed')});
      expect(await _loaderFor(env, api: apiOther, onController: (_) {}).load(4), isNull);
      expect(apiOther.reports['bytes_other'], contains('socket closed'));

      // ③ 写不进本机：带上缓存层的真实异常原文 + 没有可用路径
      final blocker = File('${env.root.path}/blocker')..writeAsStringSync('x');
      final apiCache = _FakePetCloudApi(videos: {4: fakeVideo()});
      final loaderCache = PetSkillVideoLoader(
        studentId: () => 'stu_001',
        cloud: () => apiCache,
        cache: PetSkillVideoCache(rootDir: () async => Directory(blocker.path)),
      );
      loaderCache.fileControllerBuilder = (fileName, path) => _FakeVideoController(fileName);
      expect(await loaderCache.load(4), isNotNull, reason: '上报不能影响「存不进去照样播」');
      expect(apiCache.reports['cache_save'], contains('PathExistsException'));
      expect(apiCache.reports['cache_path'], contains('没有可用本机路径'));

      // ④ 字节落盘后仍打不开（播放器 / 解码失败）
      final apiOpen = _FakePetCloudApi(videos: {4: fakeVideo()});
      final loaderOpen = _loaderFor(env, api: apiOpen, onController: (_) {});
      loaderOpen.fileControllerBuilder = (fileName, path) =>
          _FakeVideoController(fileName)..failInit = true;
      expect(await loaderOpen.load(4), isNull);
      expect(apiOpen.reports['player_open'], contains('player could not open file'));
      expect(apiOpen.reports['player_open'], contains('已重试 ${PetSkillVideoLoader.openAttempts} 次'));

      // ⑤ 冷启动偶发失败：自动重建重试，且每次重试前 await dispose 旧实例
      final apiRetry = _FakePetCloudApi(videos: {4: fakeVideo()});
      final created = <_FakeVideoController>[];
      final retryRoot = Directory('${env.root.path}/retry')..createSync(recursive: true);
      final loaderRetry = PetSkillVideoLoader(
        studentId: () => 'stu_001',
        cloud: () => apiRetry,
        cache: PetSkillVideoCache(rootDir: () async => retryRoot),
      );
      loaderRetry.fileControllerBuilder = (fileName, path) {
        final c = _FakeVideoController(fileName)..failTimes = created.length < 2 ? 1 : 0;
        created.add(c);
        return c;
      };
      final retried = await loaderRetry.load(4);
      expect(retried, isNotNull, reason: '前两次偶发失败，第三次应成功');
      expect(created, hasLength(3));
      expect(created[0].disposed, isTrue, reason: '重试前必须释放第一个实例');
      expect(created[1].disposed, isTrue, reason: '重试前必须释放第二个实例');
      expect(created[2].disposed, isFalse, reason: '成功的实例交给播放层持有');
      expect(apiRetry.reports['retry_ok'], contains('第 3 次打开成功'));
      expect(apiRetry.reports['player_open'], isNull);

      // 反面：成功 / 「还没上传」都不是故障，不应产生上报。
      // 各用一套空缓存：上面 ④ 已经往 env.cache() 落了一份 4 号文件。
      Future<PetSkillVideoLoader> freshLoader(_FakePetCloudApi api, String dir) async {
        final root = Directory('${env.root.path}/$dir')..createSync(recursive: true);
        return PetSkillVideoLoader(
          studentId: () => 'stu_001',
          cloud: () => api,
          cache: PetSkillVideoCache(rootDir: () async => root),
        )..fileControllerBuilder = (fileName, path) => _FakeVideoController(fileName);
      }

      final apiMissing = _FakePetCloudApi();
      await expectLater(
        (await freshLoader(apiMissing, 'missing')).load(4),
        throwsA(isA<PetSkillVideoUnavailable>()),
      );
      expect(apiMissing.reports, isEmpty);
      final apiOk = _FakePetCloudApi(videos: {4: fakeVideo()});
      expect(await (await freshLoader(apiOk, 'ok')).load(4), isNotNull);
      expect(apiOk.reports, isEmpty);
    });
  });

  // ── D. 视频真的不在 APK 里 ───────────────────────────────────────────

  group('视频不再打进包', () {
    test('pubspec.yaml 不再声明 assets/skills/，且目录确实不存在', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec.contains('- assets/skills/'), isFalse,
          reason: '声明了却没这个目录，flutter build 会直接失败');
      expect(Directory('assets/skills').existsSync(), isFalse,
          reason: '9 段视频（约 29MB）已移交给服务端');
    });

    test('源码里只剩注释在提 assets/skills，没有代码还在拼它', () {
      // 逐行归类：注释行 vs 真代码行。
      //
      // ⚠️ 豁免**本文件**：它自己就在 `Directory('assets/skills')` 与
      // `pubspec.contains('- assets/skills/')` 里查这个路径存不存在 ——
      // 那是判据本身，不是「还在拼资产路径」。其余文件里出现这个子串
      // 一律算代码还在用它。
      const self = 'test/pet_skill_video_source_test.dart';
      final comments = <String>[];
      final code = <String>[];
      for (final dir in ['lib', 'test']) {
        for (final entity in Directory(dir).listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          // Windows 上 listSync 给的是反斜杠，统一成正斜杠再比较。
          final rel = entity.path.replaceAll(r'\', '/');
          if (rel == self) continue;
          final lines = entity.readAsStringSync().split('\n');
          for (var i = 0; i < lines.length; i++) {
            if (!lines[i].contains('assets/skills')) continue;
            final trimmed = lines[i].trimLeft();
            // 文档注释（/// 与它的续行）、行注释、块注释里的内容都算注释。
            final isComment = trimmed.startsWith('//') ||
                trimmed.startsWith('*') ||
                trimmed.startsWith('/*');
            (isComment ? comments : code).add('$rel:${i + 1}');
          }
        }
      }
      expect(code, isEmpty,
          reason: '还有代码在拼 assets/skills —— 视频已不在 APK 里，拼出来的路径必然读不到');
      // 注释里提它是正当的（解释「视频为什么不在这里」）。这一条只钉
      // 「确实有人解释过」，避免注释被顺手删光后无人知晓。
      expect(comments, isNotEmpty);
    });
  });

  group('软解内核取源（libmpv）', () {
    test('resolve 与 load 同一套缓存/下载顺序，但不构造 VideoPlayerController',
        () async {
      final api = _FakePetCloudApi(videos: {4: fakeVideo()});
      final env2 = _Env();
      addTearDown(env2.dispose);
      final loader = PetSkillVideoLoader(
        studentId: () => 'stu_001',
        cloud: () => api,
        cache: env2.cache(),
      );

      // 缓存未命中：取字节 → 落盘 → 交出本机路径
      final first = await loader.resolve(4);
      expect(first, isA<PetVideoTarget>());
      expect(first!.path, isNotNull, reason: 'fs 部署走字节路径落盘');
      expect(first.uri, isNull);
      expect(api.calls, containsAllInOrder(['sign:4', 'download:4']));
      final callsAfterFirst = api.calls.length;

      // 第二次命中缓存，零网络
      final second = await loader.resolve(4);
      expect(second!.path, first.path);
      expect(api.calls.length, callsAfterFirst, reason: '缓存命中不再联网');
    });

    test('源码判据：libmpv 强制纯软解，生产路径不再构造 ExoPlayer 控制器', () {
      final soft = File('lib/pet/services/pet_soft_video_player.dart')
          .readAsStringSync();
      expect(soft.contains("hwdec: 'no'"), isTrue,
          reason: '必须关掉 Android 默认 auto-safe，彻底绕开系统 MediaCodec');
      final page = File('lib/pet/pages/skills_page.dart').readAsStringSync();
      expect(page.contains('PetSkillVideoLoader().resolve(widget.skill.id)'),
          isTrue, reason: '生产路径应走软解取源');
      expect(page.contains('PetSoftVideoPlayer.open(target)'), isTrue,
          reason: '生产路径应交给 libmpv 打开');
    });
  });

  // ── E. 运行时清单下发：后台新增招式/视频无需重打包 ────────────────────

  group('运行时视频清单', () {
    test('loader 按服务端新清单取字节并缓存，静态兜底里没有这一招', () async {
      PetCatalogStore.debugCatalogLoader = () async => {
        'version': 20,
        'pets': [
          {'id': 'danxiaofen', 'name': '蛋小粉'},
        ],
        'skills': [
          {'id': 30, 'name': '新招', 'petId': 'danxiaofen', 'video': true},
        ],
      };
      PetCatalogStore.debugVideoListLoader = () async => [
        ...kSkillVideos,
        const PetSkillVideoSource(
            skillId: 30, petId: 'danxiaofen', fileName: 'skill_brand_new.mp4'),
      ];
      await PetCatalogStore.I.load();
      expect(skillVideoSource(30), isNull, reason: '反证：静态表里没有 30');

      final api = _FakePetCloudApi(videos: {30: fakeVideo(seed: 30)});
      final sources = <String>[];
      final loader = _loaderFor(env, api: api, onController: sources.add);

      expect(await loader.load(30), isNotNull,
          reason: '运行时清单里有就应去服务端取字节，不该因静态表没有而拒播');
      expect(sources, ['file']);
      expect(api.calls, ['sign:30', 'download:30'],
          reason: '只走直读/字节，不额外拉清单（清单由目录加载时统一拉取）');
      expect(await env.cache().find(30, 'skill_brand_new.mp4'), isNotNull,
          reason: '新招同样落本机缓存');

      api.calls.clear();
      sources.clear();
      expect(await loader.load(30), isNotNull);
      expect(api.calls, isEmpty, reason: '第二次命中缓存零请求');
    });
  });
}
