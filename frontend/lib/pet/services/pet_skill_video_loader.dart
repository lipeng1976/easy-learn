import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:video_player/video_player.dart';

import '../../services/data_api_client.dart' show DataApiException;
import '../../services/database_service.dart';
import '../data/pet_catalog_store.dart';
import '../data/pet_cloud_sync.dart';
import '../data/pet_skill_video_source.dart';
import '../domain/pet_controller.dart';
import 'pet_skill_video_cache.dart';

/// 取这一招的视频走不通。**只有它抛给播放层**，其余失败一律返回 null。
///
/// 播放层（`skills_page.dart` 的 `_SkillPlayer`）的占位文案分三档：
///
/// | [notOnServer] | 「视频还没上传 · 先用形态立绘占位演示」 | 服务端**明确说**这一招没上传 |
/// | 其余           | 「视频暂时播放不了 · 先用形态立绘占位演示」 | 取字节本身失败、没身份、网页端…… |
///
/// ## 为什么只有「服务端明确说」才算 notOnServer
///
/// 服务端有**两处** 404，语义完全不同，只看 404 分不开：
///
/// · `GET /data/pet/skill-video/file` 查不到 `pet_skill_video` 那一行 →
///   `not_found`，消息就是「技能 N 的视频还没上传」，**无 details**
///   （`pet.js` 的 `readPetSkillVideoBytes`）；
/// · `GET /data/pet/skill-video/sign` 查到行、但字节不在服务端 →
///   `not_found` + `details.reason = 'not_on_server'`（同文件 `signPetSkillVideo`）。
///
/// 两者都翻译成 [notOnServer]。其余 404（如「技能 N 没有登记视频」= 清单里
/// 没这一招）走不到这里：`load` 开头的 `skillVideoSource` 已经挡掉了。
///
/// ⚠️ **不要**把「取字节失败」也当成 notOnServer —— 那是网络/配置问题，
/// 文案说成「还没上传」会让运维白跑一趟去翻上传脚本。
class PetSkillVideoUnavailable implements Exception {
  const PetSkillVideoUnavailable(this.skillId, {this.notOnServer = false});

  /// 哪一招取不回来。
  final int skillId;

  /// true = 服务端明确说「这一招的视频还没上传」；false = 别的原因。
  final bool notOnServer;

  @override
  String toString() =>
      'PetSkillVideoUnavailable(skillId: $skillId, notOnServer: $notOnServer)';
}

/// 内部哨兵：字节没取回来（已按原口径上报），调用方直接降级，
/// 不要再走「文件控制器」那一档（否则假控制器测试会误判成成功）。
class _BytesUnavailable implements Exception {}

/// 软解内核（libmpv）能直接打开的视频源：本机落盘文件或签名直读 URL。
///
/// 它与 [PetSkillVideoLoader.load] 返回的 `VideoPlayerController` 平行：
/// 测试路径仍走 `VideoPlayerController`，真机生产路径用这个 target 交给
/// [PetSoftVideoPlayer]，彻底绕开 ExoPlayer / 系统 MediaCodec。
class PetVideoTarget {
  const PetVideoTarget.file(this.path)
      : uri = null,
        headers = const <String, String>{};
  const PetVideoTarget.network(this.uri, this.headers) : path = null;

  final String? path;
  final Uri? uri;
  final Map<String, String> headers;

  @override
  String toString() => path != null
      ? 'PetVideoTarget.file($path)'
      : 'PetVideoTarget.network($uri)';
}

/// 技能视频的**取字节入口**：本机缓存 → 服务端直读 → 服务端字节。
///
/// ## 它替代的是什么
///
/// 2026-12-27 之前，播放层直接 `VideoPlayerController.asset('assets/skills/…')`
/// —— 视频躺在 APK 里，播放是一次**本地文件读**。现在视频在服务端
/// （047 `pet_skill_video`），播放变成一次网络动作，于是必须有人回答
/// 「这一招的字节现在从哪来」。这个文件就是那个答案。
///
/// ## 三条路，按代价从低到高
///
/// | 顺序 | 来源 | 什么时候走到 | 代价 |
/// |---|---|---|---|
/// | ① | 本机缓存（[PetSkillVideoCache]） | 这一招以前播过 | 零网络，秒开 |
/// | ② | 服务端**签名直读**（`networkUrl`） | 缓存没有、部署是对象存储 | 流式，字节不过函数 |
/// | ③ | 服务端**字节**（`downloadBytes`） | ②不可用（`IMAGE_DRIVER=fs` / 签发失败） | 整段进内存，再落盘 |
///
/// ②③ 的分工与作业附件逐字相同（见 `lib/widgets/attachment_player.dart`
/// 的 `_VideoBody` 那张表）：函数计算响应体上限 32 MiB，直读那条绕开它。
/// 技能视频 2.6~5.0MB 全在限内，所以 ③ 在这里**走得通** —— 但 ② 仍然是
/// 主路：它能让播放器边下边播，而不是等整段落盘。
///
/// ③ 取回来的字节**顺手写进 ①** —— 这是「缓存的本机，本机没缓存才下载」
/// 的后半句。写缓存失败不算错（磁盘满/没权限），那次播放照常能用。
///
/// ## 为什么大多数失败收成 null，只有一种抛 [PetSkillVideoUnavailable]
///
/// 与 `HomeworkImageReader.directRead` 同一条口径：播放层拿不到控制器时
/// 会降级成「形态立绘 + 招名台词 + 2s 假进度」占位，**不空白也不卡死**。
/// 把异常抛出去等于让一次「取字节失败」变成一次「页面报错」。
///
/// 但**不是随便吞掉**：每一种失败都打一行 [debugPrint]，所以「为什么走了慢路」
/// 在日志里看得见 —— 不打的话，「直读没生效」与「本来就没走直读」完全一样。
///
/// 唯一要抛的是 [PetSkillVideoUnavailable]：播放层的占位文案**分三档**
/// （「视频待导入」/「视频还没上传」/「视频暂时播放不了」），而这三档在
/// 「返回 null」这条路上是**分不出来**的 —— null 只说明「没拿到」，
/// 不说明为什么。硬要在调用方猜，就会把「这一招还没上传视频」说成
/// 「播放器坏了」，而运维该做的两件事完全相反（前者去上传，后者查网络）。
/// 详见 [PetSkillVideoUnavailable]。
///
/// ## Web 端走不了 ②，也走不了 ③ 的落盘
///
/// 签名放在请求头里（桶是私有的），而浏览器的 `<video>` 元素加不上自定义头
/// —— 拿到的地址会 403。所以 [kIsWeb] 时直接返回 null，播放层降级占位。
/// 这与作业附件网页版「播不了内联视频」是同一条产品限制
/// （见 `lib/widgets/video_source_stub.dart`）。
class PetSkillVideoLoader {
  PetSkillVideoLoader({
    String Function()? studentId,
    PetCloudApi? Function()? cloud,
    PetSkillVideoCache? cache,
    VideoPlayerController Function(String path)? controllerFactory,
  })  : _studentId = studentId,
        _cloud = cloud ?? _defaultCloud,
        _cache = cache ?? PetSkillVideoCache(),
        _controllerFactory = controllerFactory;

  /// 当前学生 id。默认从 [PetController] 取（与宠物模块其余部分同一条路）。
  final String Function()? _studentId;

  /// 云端接口。返回 null = 纯本地模式（视频取不回来，播放层降级占位）。
  final PetCloudApi? Function()? _cloud;

  /// 不注入 [cloud] 时的默认取法：与 [ensurePetModules] 装配
  /// `HttpPetCloudApi` 的那一行同一条路 —— 有云端就包一层，没有就 null。
  static PetCloudApi? _defaultCloud() {
    final api = DatabaseService.cloud?.api;
    return api == null ? null : HttpPetCloudApi(api);
  }

  /// 把一次失败原因打进本机日志，并顺手报给服务端（诊断用，**绝不抛**）。
  ///
  /// 鸿蒙/卓易通真机拿不到 logcat，失败原文只有经 `/data/pet/skill-video/diagnostic`
  /// 才看得见。离线、未登录、服务端老版本没这条路由一律静默忽略 ——
  /// 上报是诊断层，不能把「视频播不了」变成「页面报错」。
  static void reportFailure(
    String message, {
    required int skillId,
    required String stage,
    PetCloudApi? api,
    String? studentId,
  }) {
    debugPrint(message);
    final cloud = api ?? _defaultCloud();
    final sid = studentId ??
        (Get.isRegistered<PetController>()
            ? Get.find<PetController>().currentStudentId
            : '');
    if (cloud == null || sid.isEmpty) return;
    unawaited(() async {
      try {
        await cloud.reportSkillVideoDiagnostic(
          studentId: sid,
          skillId: skillId,
          stage: stage,
          reason: message,
        );
      } catch (cause) {
        debugPrint('技能 $skillId 诊断上报失败（忽略）：$cause');
      }
    }());
  }

  /// 一次打开最多试几次（首次 + 重试）。
  ///
  /// 2026-12-27 真机实证：冷启动/首页数据集中加载时 `ExoPlayer` 会偶发
  /// `Unexpected runtime error` 或 `MediaCodecVideoRenderer error`，但几十秒后
  /// 点同一批视频又能正常播完（18:53:03 skill 11 失败、18:53:15 skill 10 成功）。
  /// 因此打开失败不是「这个文件坏了」，重建控制器再试通常就能过。
  static const int openAttempts = 3;

  /// 两次尝试之间的喘息，让上一次 `dispose()` 的原生解码器真正释放。
  static const Duration retryDelay = Duration(milliseconds: 400);

  final PetSkillVideoCache _cache;

  /// 测试接缝：`flutter test` 里没有原生 video_player 平台实现，
  /// 用它注入假控制器。**只在 ②③ 都成功拿到东西之后**才被调用 ——
  /// 它收到的 [String] 是素材文件名（不是资产路径，视频已不在 APK 里）。
  final VideoPlayerController Function(String path)? _controllerFactory;

  /// 打开一个控制器；失败则 **await dispose** 后重建再试，最多 [openAttempts] 次。
  ///
  /// 两个要点：
  /// · 每次都调用 [factory] 新建实例 —— `initialize()` 失败的控制器不可复用；
  /// · `await controller.dispose()` 而不是 fire-and-forget —— 否则上一次的
  ///   ExoPlayer/MediaCodec 还在 `release()`，新实例就跟它抢同一个解码器。
  ///
  /// 成功（含重试后成功）返回可用控制器；重试后仍失败才上报 [stage] 并返回 null。
  /// [context] 懒求值：只有真失败时才读落盘文件算 `bytes/md5`，别拖慢每次正常播放。
  Future<VideoPlayerController?> _openWithRetry(
    VideoPlayerController? Function() factory, {
    required int skillId,
    required String stage,
    required String Function() context,
    PetCloudApi? api,
    String? studentId,
  }) async {
    Object? lastCause;
    for (var attempt = 1; attempt <= openAttempts; attempt++) {
      final controller = factory();
      if (controller == null) return null;
      try {
        await controller.initialize();
        if (attempt > 1) {
          reportFailure('技能 $skillId 第 $attempt 次打开成功（stage=$stage）',
              skillId: skillId, stage: 'retry_ok', api: api, studentId: studentId);
        }
        return controller;
      } catch (cause) {
        lastCause = cause;
        await controller.dispose();
        if (attempt < openAttempts) {
          await Future<void>.delayed(retryDelay);
        }
      }
    }
    reportFailure('技能 $skillId ${context()}（已重试 $openAttempts 次）：$lastCause',
        skillId: skillId, stage: stage, api: api, studentId: studentId);
    return null;
  }

  /// 取这一招的播放控制器。返回 null = 三条路都走不通，调用方降级占位。
  ///
  /// ⚠️ **只在「已解锁并点了播放」之后调用** —— 这是「解锁了特技才首次加载」
  /// 的实现位置：调用点就是播放层的 `initState`，而播放层只在解锁后挂得上去。
  /// 这里不做「有没有解锁」的判断：那是播放层的职责，重复一遍只会多出
  /// 一个可能不一致的第二判据。
  Future<VideoPlayerController?> load(int skillId) async {
    final source = PetCatalogStore.I.skillVideoSource(skillId);
    // 清单里没有这一招：连缓存都不查。去问服务端只会拿到
    // 「技能 N 没有登记视频」（400），而那不是故障。
    if (source == null) {
      debugPrint('技能 $skillId 没有登记视频，不取字节');
      return null;
    }

    final studentId = _resolveStudentId();
    if (studentId.isEmpty) {
      // 没身份 ⇒ 没法定位「这个孩子看得见哪些视频」（路由层要它做越界校验）。
      // 这不是错误，是还没登录/还没切孩子 —— 播放层照常降级。
      debugPrint('技能视频：没有学生身份，跳过取字节（skillId=$skillId）');
      return null;
    }
    if (kIsWeb) {
      debugPrint('技能视频：网页端加不上签名头，跳过（skillId=$skillId）');
      return null;
    }

    final api = _cloud?.call();
    if (api == null) {
      debugPrint('技能视频：纯本地模式没有云端接口，跳过（skillId=$skillId）');
      return null;
    }

    // ── ① 本机缓存 ────────────────────────────────────────────────────
    final cached = await _cache.find(skillId, source.fileName);
    if (cached != null) {
      debugPrint('技能 $skillId 命中本机缓存：${cached.path}');
      return _openWithRetry(
        () => _newController(source.fileName, cached.path),
        skillId: skillId,
        stage: 'cache_open',
        context: () => '本机缓存打不开：${cached.path}（${_fileFacts(cached.path)}）',
        api: api,
        studentId: studentId,
      );
    }

    // ── ② 服务端签名直读 ──────────────────────────────────────────────
    final direct = await _trySign(api, studentId, skillId);
    if (direct != null) {
      try {
        final uri = Uri.tryParse(direct.url);
        if (uri == null || !uri.hasScheme) {
          throw ArgumentError('直读地址不是合法 URL：${direct.url}');
        }
        final controller = await _openWithRetry(
          () => _networkController(uri, direct.headers),
          skillId: skillId,
          stage: 'direct_open',
          context: () => '直读打不开，改走字节路径：${direct.url}',
          api: api,
          studentId: studentId,
        );
        if (controller != null) {
          // 直读**不落缓存**：字节是流式来的，没有一份完整字节可存。
          // 于是每一播都要重签一次 —— 这是刻意的取舍，见类注释末段。
          debugPrint('技能 $skillId 走服务端直读：${direct.url}');
          return controller;
        }
      } catch (cause) {
        reportFailure('技能 $skillId 直读地址异常，改走字节路径：$cause',
            skillId: skillId, stage: 'direct_open', api: api, studentId: studentId);
      }
    }

    // ── ③ 服务端字节（唯一兜底，也是缓存未命中时的正路）───────────────
    return _loadViaBytes(api, studentId, skillId, source);
  }

  /// 软解内核用的取源入口：与 [load] 完全相同的「缓存 → 直读 → 字节」
  /// 顺序和权限校验，但**不构造 `VideoPlayerController`**，只交出可播的
  /// 本地路径或签名 URL。视频字节、缓存命名都不变。
  Future<PetVideoTarget?> resolve(int skillId) async {
    final source = PetCatalogStore.I.skillVideoSource(skillId);
    if (source == null) return null;
    final studentId = _resolveStudentId();
    if (studentId.isEmpty || kIsWeb) return null;
    final api = _cloud?.call();
    if (api == null) return null;

    final cached = await _cache.find(skillId, source.fileName);
    if (cached != null) return PetVideoTarget.file(cached.path);

    final direct = await _trySign(api, studentId, skillId);
    if (direct != null) {
      final uri = Uri.tryParse(direct.url);
      if (uri != null && uri.hasScheme) {
        return PetVideoTarget.network(uri, direct.headers);
      }
      reportFailure('技能 $skillId 直读地址不是合法 URL：${direct.url}',
          skillId: skillId, stage: 'direct_open', api: api, studentId: studentId);
    }
    try {
      final path = await _downloadToCache(api, studentId, skillId, source);
      return path == null ? null : PetVideoTarget.file(path);
    } on _BytesUnavailable {
      return null;
    }
  }

  String _resolveStudentId() {
    final hook = _studentId;
    if (hook != null) return hook();
    if (!Get.isRegistered<PetController>()) return '';
    return Get.find<PetController>().currentStudentId;
  }

  /// 签一次直读。返回 null 表示「这条路现在不可用」，调用方走 ③。
  ///
  /// ⚠️ 三种 null 都**不是故障**，处置相同（退 ③），但日志要分开 ——
  /// 「这个部署没有直读」与「视频还没上传」在排查时是两件事。
  Future<({String url, Map<String, String> headers})?> _trySign(
      PetCloudApi api, String studentId, int skillId) async {
    try {
      return await api.signSkillVideo(studentId, skillId);
    } on DataApiException catch (e) {
      debugPrint(
        '技能 $skillId 直读签发不可用（${e.code} '
        '${e.details?['reason'] ?? '-'})，改走字节路径：${e.message}',
      );
      return null;
    } catch (e) {
      debugPrint('技能 $skillId 直读签发失败，改走字节路径：$e');
      return null;
    }
  }

  Future<VideoPlayerController?> _loadViaBytes(
    PetCloudApi api,
    String studentId,
    int skillId,
    PetSkillVideoSource source,
  ) async {
    final String? path;
    try {
      path = await _downloadToCache(api, studentId, skillId, source);
    } on _BytesUnavailable {
      return null;
    }
    return _openWithRetry(
      () => _fileController(source.fileName, path),
      skillId: skillId,
      stage: 'player_open',
      context: () => '字节落盘后仍打不开（path=$path, ${_fileFacts(path)}）',
      api: api,
      studentId: studentId,
    );
  }

  /// 取字节并写进本机缓存，返回可播的本机路径；失败按原口径上报并返回 null，
  /// 唯一例外是「服务端明确说还没上传」时抛 [PetSkillVideoUnavailable]。
  Future<String?> _downloadToCache(
    PetCloudApi api,
    String studentId,
    int skillId,
    PetSkillVideoSource source,
  ) async {
    final Uint8List bytes;
    try {
      bytes = await api.downloadSkillVideo(studentId, skillId);
    } on DataApiException catch (e) {
      // 只有「服务端明确说这一招还没上传」值得抛出去让播放层换文案
      // （判据见 [_isSkillVideoNotUploaded]）；其余都还只是「没拿到」，
      // 播放层照常降级成「视频暂时播放不了」。
      if (_isSkillVideoNotUploaded(e)) {
        debugPrint('技能 $skillId 的视频还没上传（${e.message}）');
        throw PetSkillVideoUnavailable(skillId, notOnServer: true);
      }
      reportFailure('技能 $skillId 取字节失败（${e.code} '
          '${e.details?['reason'] ?? '-'}）：${e.message}',
          skillId: skillId, stage: 'bytes_api', api: api, studentId: studentId);
      throw _BytesUnavailable();
    } catch (e) {
      reportFailure('技能 $skillId 取字节失败：$e',
          skillId: skillId, stage: 'bytes_other', api: api, studentId: studentId);
      throw _BytesUnavailable();
    }

    // 写进本机缓存：下一次播放就不必再联网。存不进去不算错。
    final saved = await _cache.save(
      skillId,
      source.fileName,
      bytes,
      onFailure: (cause) => reportFailure(
        '技能 $skillId 字节写不进本机（这次播完仍需联网）：$cause',
        skillId: skillId,
        stage: 'cache_save',
        api: api,
        studentId: studentId,
      ),
    );
    final path = saved?.path;
    if (path == null) {
      // 没拿到 path 时 _fileController 会撞 File(null!)；这一档单独报，
      // 与 cache.save 内部的具体异常互补。
      reportFailure('技能 $skillId 字节写不进本机（没有可用本机路径）',
          skillId: skillId, stage: 'cache_path', api: api, studentId: studentId);
    }
    return path;
  }

  /// 落盘文件的字节数与 MD5，随打开失败一起上报。
  ///
  /// 真机拿不到 logcat，这一串是把「传输截断/损坏」与「设备解码器失败」
  /// 一刀切开的唯一证据：和服务端 `pet_skill_video.byte_size` / 对象 MD5
  /// 对得上，问题就一定在播放器一侧。
  String _fileFacts(String? path) {
    if (path == null) return 'facts=no_path';
    try {
      final bytes = File(path).readAsBytesSync();
      return 'bytes=${bytes.length} md5=${md5.convert(bytes)}';
    } catch (e) {
      return 'facts=unreadable($e)';
    }
  }

  /// 服务端有没有**明确说**「这一招的视频还没上传」。
  ///
  /// 两处 404 都算（判据表见 [PetSkillVideoUnavailable]）：
  /// · `pet.js` 的 `readPetSkillVideoBytes` 查不到行 → 404，消息里就带「还没上传」，
  ///   **没有 details** —— 所以不能只看 `details['reason']`；
  /// · `signPetSkillVideo` 查到行但字节不在服务端 → 404 + `reason=not_on_server`。
  ///
  /// 用消息文本兜第一处不是偷懒：那条 404 没带任何机器可读字段，
  /// 而它的消息只可能是那一句话。真正加字段要动 `notFound` 便利函数
  /// （它不接受 details），代价大过收益 —— 见 `_isSkillVideoNotUploaded` 的存在理由。
  static bool _isSkillVideoNotUploaded(DataApiException e) {
    if (e.details?['reason'] == 'not_on_server') return true;
    return e.code == 'not_found' && e.message.contains('还没上传');
  }

  // ── 控制器构造：三个测试接缝 ─────────────────────────────────────────
  //
  // 抽成三个方法而不是三处内联，是为了让测试能**只换构造、不换流程**：
  // 流程（缓存→直读→字节）由 [PetCloudApi] 的假件驱动，
  // 构造由这三个方法驱动。两件事分开钉，红的时候才知道红在哪一层。

  @visibleForTesting
  VideoPlayerController Function(String fileName, String path)?
      fileControllerBuilder;

  @visibleForTesting
  VideoPlayerController Function(Uri uri, Map<String, String> headers)?
      networkControllerBuilder;

  VideoPlayerController? _newController(String fileName, String path) {
    final factory = _controllerFactory;
    if (factory != null) return factory(fileName);
    return fileControllerBuilder?.call(fileName, path);
  }

  VideoPlayerController _fileController(String fileName, String? path) {
    final factory = _controllerFactory;
    if (factory != null) return factory(fileName);
    final builder = fileControllerBuilder;
    if (builder != null) return builder(fileName, path ?? '');
    // 生产路径：`video_player` 没有内存源，只能落盘后按文件播。
    return VideoPlayerController.file(File(path!));
  }

  VideoPlayerController _networkController(
      Uri uri, Map<String, String> headers) {
    final factory = _controllerFactory;
    if (factory != null) return factory(uri.toString());
    final builder = networkControllerBuilder;
    if (builder != null) return builder(uri, headers);
    return VideoPlayerController.networkUrl(uri, httpHeaders: headers);
  }
}
