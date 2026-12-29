import '../data/pet_asset_store.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart';

import '../data/pet_catalog_store.dart';
import '../data/skills.dart';
import '../domain/pet_controller.dart';
import '../domain/points_ledger.dart';
import '../services/pet_skill_video_loader.dart';
import '../services/pet_soft_video_player.dart';
import '../theme/pet_theme.dart';
import '../widgets/name_dialog.dart';
import 'pet_home_page.dart';

/// 仅测试可替换：`video_player` 在没有原生平台实现的 `flutter test` 里
/// 初始化不了，用它注入假控制器验证「已登记视频的招播真实视频、播完回落」。
///
/// 参数是**素材文件名**（如 `skill_ice_barrier.mp4`），不再是资产路径 ——
/// 2026-12-26 起视频不再打进 APK，见 [PetSkillVideoLoader]。
@visibleForTesting
VideoPlayerController Function(String assetPath)? debugSkillVideoControllerFactory;

/// 仅测试可替换：整段跳过取字节，直接用 [PetSkillVideoLoader.load] 的返回值
/// 当控制器。设了它，[debugSkillVideoControllerFactory] 仍生效（工厂优先）。
@visibleForTesting
Future<VideoPlayerController?> Function(int skillId)? debugSkillVideoLoader;

/// §8.6 必杀技清单（8 条 + 新增第 9 条冰莲环爆）+ §8.4 形态/视频缺失兜底。
/// 已登记到 `PetCatalogStore.I.skillVideoSources` 的招用 video_player 播放服务端视频（首次惰性下载
/// + 本机缓存，见 [PetSkillVideoLoader]），播完（或点跳过）进入 0.6s 形态过场；
/// 未登记视频、或播放器初始化失败的招，降级为「形态立绘 + 招名台词 + 2s 假进度」
/// 占位，不留空白也不卡死。
///
/// 合入主工程的改造（与评审版的差异）：
/// · [PetController.unlockSkill] / [PetController.renameSkill] 已异步化，
///   [_unlockFlow] / [_renameFlow] 的 onSubmit 相应 await。
/// · 评审壳的 AppNav / 壳版 ProfilePage 换成 GetX 原生导航；
///   「去个人信息页换鱼干」跳主工程 `/profile` 命名路由
///   （主工程个人信息页自带积分兑鱼干入口，见 profile_page.dart）。
class SkillsPage extends StatefulWidget {
  const SkillsPage({super.key});

  /// 上一次 [_SkillPlayerState] 释放原生解码器的 Future。
  ///
  /// 用户点「跳过」或系统返回键退出播放时，`controller.dispose()` 是异步的；
  /// 紧接着再点播放，新 ExoPlayer 会撞上尚未 release 完的旧 MediaCodec 实例
  /// （表现为「第一次播成功、后面接连失败」）。用页面级门闩把「释放→下一次
  /// 打开」串行化，补上 [PetSkillVideoLoader] 内部重试之外的跨播放保护。
  static Future<void> _playerReleaseGate = Future.value();

  /// 释放完成后留给系统解码器的喘息时间，与 loader 的 `retryDelay` 同档。
  /// `flutter test` 里用假控制器（没有原生解码器、平台通道也不完整），
  /// 置 Duration.zero 直接跳过门闩，避免遗留 Timer 或永远 pending 的 dispose。
  static Duration releaseSettleDelay = const Duration(milliseconds: 400);

  static Future<void> _awaitPreviousRelease() =>
      releaseSettleDelay > Duration.zero ? _playerReleaseGate : Future.value();

  static void _enqueueRelease(Future<void> Function() release) {
    if (releaseSettleDelay <= Duration.zero) {
      unawaited(release().catchError((_) {}));
      return;
    }
    // 串行挂到页面级门闩：必须 await 原生释放再留出喘息，
    // 下一次点播放才允许构造新的解码实例。
    _playerReleaseGate = _playerReleaseGate.catchError((_) {}).then((_) async {
      try {
        await release();
      } catch (_) {
        // 真机偶发平台通道异常时不能让门闩带上错误，否则后续播放全卡死。
      }
      await Future<void>.delayed(releaseSettleDelay);
    });
  }

  @override
  State<SkillsPage> createState() => _SkillsPageState();
}

class _SkillsPageState extends State<SkillsPage> {
  final c = Get.find<PetController>();
  final l = Get.find<PointsLedger>();
  final playing = Rxn<SkillDef>();
  final transitioning = Rxn<SkillDef>(); // V2-001 播放后形态过场

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: PetTheme.pageGradient()),
        child: SafeArea(
          child: Obx(() => Stack(children: [
            Column(
              children: [
                _topBar(c),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Obx(() => Row(
                        children: [
                          const Icon(Icons.restaurant_rounded,
                              size: 16, color: PetTheme.fishBlue),
                          const SizedBox(width: 6),
                          Text('鱼干 ${l.fish.value}',
                              style: const TextStyle(
                                  fontSize: PetType.body, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
                          const Spacer(),
                          Text(PetController.kAllSkillsUnlocked
                              ? '上限 ${visibleSkillsForPet(c.activePetId.value).length} 条 · 暂全部放开，直接播放'
                              : '上限 ${visibleSkillsForPet(c.activePetId.value).length} 条 · 只能用鱼干学会',
                              style: const TextStyle(fontSize: PetType.caption, color: PetTheme.textSub)),
                        ],
                      )),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
                    itemCount: visibleSkillsForPet(c.activePetId.value).length,
                    separatorBuilder: (_, _) => const SizedBox(height: 9),
                    itemBuilder: (_, i) => _skillCard(c, visibleSkillsForPet(c.activePetId.value)[i], context),
                  ),
                ),
              ],
            ),
            if (playing.value != null)
              _SkillPlayer(
                asset: playing.value!.isIce ? c.icePortraitAsset : c.portraitAsset,
                skill: playing.value!,
                displayName: c.skillName(playing.value!.id),
                videoFile: PetCatalogStore.I.skillVideoSource(playing.value!.id)?.fileName,
                onClose: () {
                  final s = playing.value;
                  playing.value = null;
                  if (s != null) {
                    // V2-001：先留招名台词，再走 0.6s 形态过场，最后回落宠物主页
                    c.bubbleText.value = '「${c.skillName(s.id)}」演完啦，好看吗？';
                    transitioning.value = s;
                    // v38 必杀技交互增强：播完 +1 亲密度，并在「演完啦」
                    // 后面追加一句宠物反馈（skillReward 内部拼接，不覆盖）。
                    // 不 await：过场动画自己跑 0.6s，亲密度与台词异步落定。
                    unawaited(c.skillReward(skillName: c.skillName(s.id)));
                  }
                },
              ),
            if (transitioning.value != null)
              _FormTransition(
                skill: transitioning.value!,
                displayName: c.skillName(transitioning.value!.id),
                onDone: () {
                  transitioning.value = null;
                  // 回落宠物主页：只要栈里还有上一页（正常链路是宠物主页，
                  // 下面是个人信息页），就只弹掉必杀技页本身。
                  // 不能 offAll —— 会把来时的 /profile 等整栈清掉，回来后
                  // 宠物主页的返回键点不动，用户只觉得「卡住了」。
                  if (Get.key.currentState?.canPop() ?? false) {
                    Get.back();
                  } else {
                    Get.offAll(() => const PetHomePage());
                  }
                },
              ),
          ])),
        ),
      ),
    );
  }

  Widget _topBar(PetController c) => Container(
        height: 54,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: PetTheme.bgTop.withValues(alpha: 0.9),
          border: Border(bottom: BorderSide(color: PetTheme.accent.withValues(alpha: 0.18))),
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Get.back(),
              icon: const Icon(Icons.arrow_back_ios_new_rounded,
                  size: 19, color: PetTheme.textMain),
            ),
            const Text('必杀技',
                style: TextStyle(fontSize: PetType.screenTitle, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
            const Spacer(),
            Obx(() => Text('已学会 ${c.unlockedSkillCount()}/${visibleSkillsForPet(c.activePetId.value).length}',
                style: const TextStyle(fontSize: PetType.label, color: PetTheme.textSub))),
            const SizedBox(width: 12),
          ],
        ),
      );

  /// §8.2 步 1~3：解锁 → 命名弹窗 → 播放（三步闭环）
  void _unlockFlow(PetController c, SkillDef s, BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => NameDialog(
        title: '给第 ${s.id} 招起个名字',
        prefill: s.name,
        previousNames: c.previousNamesFor(s.id),
        policy: c.namePolicy,
        // 官方建议名是运营给定内容（第 2 招「毛毛球滚攻」含「滚」），
        // 原样确认必须放行，否则「就叫这个」永远被拒、看起来像卡住。
        allowPrefill: true,
        // 「先不改名」= 用官方招名直接解锁，不是取消兑换。
        onSkip: () async {
          if (!await c.unlockSkill(s)) return;
          playing.value = s;
        },
        onSubmit: (name) async {
          // 先扣鱼干解锁，成功再改名（扣费失败时名字不落地）。
          if (!await c.unlockSkill(s)) return;
          // 原样用官方招名时不必再走 renameSkill（官方名可能过不了敏感词表）。
          if (name != s.name) await c.renameSkill(s.id, name);
          playing.value = s;
        },
      ),
    );
  }

  void _renameFlow(PetController c, SkillDef s, BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => NameDialog(
        title: '给「${c.skillName(s.id)}」改名',
        prefill: c.skillName(s.id),
        previousNames: c.previousNamesFor(s.id),
        policy: c.namePolicy,
        allowPrefill: true,
        onSubmit: (name) async {
          // 原样确认当前名字 = 不改名，直接收起弹窗（当前名是官方名时
          // 也可能过不了敏感词表，但用户本来就没改）。
          if (name == c.skillName(s.id)) return;
          await c.renameSkill(s.id, name);
        },
      ),
    );
  }

  Widget _skillCard(PetController c, SkillDef s, BuildContext context) => Obx(() {
        final owned = c.isSkillUnlocked(s.id);
        final hasVideo = PetCatalogStore.I.hasSkillVideo(s.id);
        final prereq = gatePrerequisites(s);
        final gateLocked = prereq.any((x) => !c.isSkillUnlocked(x.id));
        final enoughFish = l.fish.value >= s.price;
        final displayName = c.skillName(s.id);

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: PetTheme.warmCard(radius: 16),
          child: Row(
            children: [
              // 序号 / 形态缩略
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: (s.isIce ? PetTheme.iceAccent : PetTheme.accent).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(PetRadius.card),
                ),
                child: Icon(
                  s.isIce ? Icons.ac_unit_rounded : Icons.auto_awesome_rounded,
                  color: s.isIce ? PetTheme.iceAccent : PetTheme.accent,
                  size: 24,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text('${s.id}. $displayName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: PetType.strong, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
                      ),
                      const SizedBox(width: 6),
                      if (s.isIce) _tag('冰雪形态', PetTheme.iceAccent),
                      // BUG-005：仅「已学会但视频未导入/就绪」显示待导入角标
                      if (owned && !hasVideo) _tag('待导入', PetTheme.textSub),
                    ]),
                    const SizedBox(height: 5),
                    Text(
                      owned
                          ? (s.demo ? '首包示范 · 不可改名' : '已学会 · 点右侧播放，可改名')
                          : gateLocked
                              ? '先学会前面 ${prereq.length} 招'
                              : enoughFish
                                  ? '用 ${s.price} 鱼干学会，让${c.petName.value}变强'
                                  : '用 ${s.price} 鱼干学会 · 鱼干不够，先去换一些？',
                      style: const TextStyle(fontSize: PetType.caption, color: PetTheme.textSub),
                    ),
                    if (!owned && !enoughFish && !gateLocked)
                      SizedBox(
                        height: PetTheme.minTapTarget,
                        child: TextButton(
                          onPressed: () => Get.toNamed('/profile'),
                          child: const Text('去个人信息页换鱼干 →',
                              style: TextStyle(fontSize: PetType.caption, color: PetTheme.accent)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: PetTheme.minTapTarget,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: owned
                            ? PetTheme.iceAccent.withValues(alpha: 0.2)
                            : (enoughFish && !gateLocked ? PetTheme.accent : PetTheme.disabled),
                        foregroundColor: owned ? PetTheme.iceAccent : Colors.white,
                        disabledBackgroundColor: PetTheme.disabled,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PetRadius.field)),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: gateLocked
                          ? null
                          : () {
                              if (owned) {
                                playing.value = s;
                              } else if (enoughFish) {
                                _unlockFlow(c, s, context);
                              }
                            },
                      child: Text(
                        owned ? '播放' : (gateLocked ? '未解锁' : '用 ${s.price} 鱼干学会'),
                        style: const TextStyle(fontSize: PetType.caption, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  if (owned && !s.fixed)
                    SizedBox(
                      height: PetTheme.minTapTarget,
                      child: TextButton(
                        onPressed: () => _renameFlow(c, s, context),
                        child: const Text('改名',
                            style: TextStyle(fontSize: PetType.caption, color: PetTheme.textSub)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      });

  Widget _tag(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(PetRadius.tag),
        ),
        child: Text(text, style: TextStyle(fontSize: PetType.micro, color: color, fontWeight: FontWeight.w600)),
      );
}

/// 必杀技播放层：有登记视频就播真实视频（首次从服务端惰性下载 + 本机缓存，
/// 见 [PetSkillVideoLoader]），取不回来或播放器起不来就降级为
/// [_PlaceholderPlayer] 的 2s 占位。
///
/// 视频统一 1280×720 / ≈15s（含音轨），按 AspectRatio 铺满卡片，
/// 点画面暂停/继续，点右上角「跳过」立即结束进入过场。
class _SkillPlayer extends StatefulWidget {
  final String asset;
  final SkillDef skill;
  final String displayName;

  /// 素材清单里的文件名（[PetSkillVideoSource.fileName]）；null = 未登记。
  /// 只用于「有没有登记视频」的判断与测试日志，不再当资产路径拼。
  final String? videoFile;
  final VoidCallback onClose;
  const _SkillPlayer({
    required this.asset,
    required this.skill,
    required this.displayName,
    required this.videoFile,
    required this.onClose,
  });

  @override
  State<_SkillPlayer> createState() => _SkillPlayerState();
}

/// 视频取不回来的原因分档。决定 [_PlaceholderPlayer] 的文案：
/// - [notRegistered]：素材清单（`kSkillVideos`）里根本没有这一招（待导入）；
/// - [notOnServer]：**服务端明确说**这一招还没上传（见
///   [PetSkillVideoUnavailable] 的判据表 —— 只有那条 404 算）；
/// - [playbackFailed]：别的原因（取字节失败 / 没身份 / 网页端 / 播放器起不来）。
///   默认档，与改造前行为一致。
enum _SkillUnavailable { notRegistered, notOnServer, playbackFailed }

class _SkillPlayerState extends State<_SkillPlayer> {
  /// 测试注入路径的假/旧控制器；生产路径走 [_soft]。
  VideoPlayerController? _controller;
  PetSoftVideoPlayer? _soft;
  bool _loading = false;
  bool _videoFailed = false;
  bool _closed = false;

  /// 视频取不回来的原因分档，决定占位文案（见 [_SkillUnavailable]）。
  _SkillUnavailable _unavailable = _SkillUnavailable.playbackFailed;

  /// 当前这一招的服务端素材文件名；首帧取父页传入值，目录到齐后按运行时清单刷新。
  String? _videoFile;

  bool get _hasRegisteredVideo =>
      _videoFile != null && _videoFile!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _videoFile = widget.videoFile;
    // 冷启动直接进技能页时清单可能还在路上：无条件起 _initVideo，
    // 由它等目录/视频清单拉完再判「这一招有没有视频」。
    unawaited(_initVideo());
  }

  Future<void> _initVideo() async {
    // 先让出一次微任务：初始化同步失败时也不在 initState 里 setState。
    await null;
    await PetCatalogStore.I.ensureLoaded();
    if (!mounted) return;
    final source = PetCatalogStore.I.skillVideoSource(widget.skill.id);
    if (source == null) {
      _videoFile = null;
      _unavailable = _SkillUnavailable.notRegistered;
      _fallbackToPlaceholder();
      return;
    }
    if (_videoFile != source.fileName) {
      setState(() => _videoFile = source.fileName);
    }
    _loading = true;
    // 上一次播放（或点跳过/返回键退出）的原生解码器必须先释放完。
    await SkillsPage._awaitPreviousRelease();
    if (!mounted) return;
    final factory = debugSkillVideoControllerFactory;
    if (factory != null) {
      // 测试注入：跳过取字节，直接造假控制器（路径参数语义保留，传文件名）。
      await _startController(
          factory(_videoFile ?? ''), playbackFailureIsReal: false);
      return;
    }
    // 生产路径：软解内核 libmpv（hwdec=no），彻底绕开系统 MediaCodec。
    final injectedLoader = debugSkillVideoLoader;
    if (injectedLoader == null) {
      await _initSoft();
      return;
    }
    // 测试注入路径：沿用 [PetSkillVideoLoader.load] 与假控制器。
    final loader = injectedLoader(widget.skill.id);
    VideoPlayerController? controller;
    try {
      controller = await loader;
      if (controller == null) {
        // 取不回来，但**不知道为什么**（没身份 / 网页端 / 取字节失败）——
        // 一律落在 [playbackFailed] 档。只有 [PetSkillVideoUnavailable]
        // 能把「服务端说还没上传」这一档从 null 里分出来。
        _unavailable = _SkillUnavailable.playbackFailed;
        _fallbackToPlaceholder();
        return;
      }
      await _startController(controller, playbackFailureIsReal: true);
    } on PetSkillVideoUnavailable catch (e) {
      if (!mounted) return;
      _unavailable = e.notOnServer
          ? _SkillUnavailable.notOnServer
          : _SkillUnavailable.playbackFailed;
      _fallbackToPlaceholder();
    } catch (_) {
      if (!mounted) {
        _disposeController(controller);
        return;
      }
      _unavailable = _SkillUnavailable.playbackFailed;
      _fallbackToPlaceholder();
    }
  }

  /// 生产路径：取源（缓存 → 直读 → 字节，与旧路径同一套）→ libmpv 软解起播。
  Future<void> _initSoft() async {
    PetVideoTarget? target;
    try {
      target = await PetSkillVideoLoader().resolve(widget.skill.id);
    } on PetSkillVideoUnavailable catch (e) {
      if (!mounted) return;
      _unavailable = e.notOnServer
          ? _SkillUnavailable.notOnServer
          : _SkillUnavailable.playbackFailed;
      _fallbackToPlaceholder();
      return;
    } catch (e) {
      if (!mounted) return;
      PetSkillVideoLoader.reportFailure(
        '技能 ${widget.skill.id} 软解取源失败：$e',
        skillId: widget.skill.id,
        stage: 'mpv_source',
      );
      _fallbackToPlaceholder();
      return;
    }
    if (!mounted) return;
    if (target == null) {
      _fallbackToPlaceholder();
      return;
    }
    final soft = await PetSoftVideoPlayer.open(target);
    if (!mounted) {
      await soft?.release();
      return;
    }
    if (soft == null) {
      PetSkillVideoLoader.reportFailure(
        '技能 ${widget.skill.id} libmpv 软解打不开（$target）',
        skillId: widget.skill.id,
        stage: 'mpv_open',
      );
      _fallbackToPlaceholder();
      return;
    }
    _soft = soft;
    soft.addListener(_onSoftTick);
    try {
      await soft.play();
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      PetSkillVideoLoader.reportFailure(
        '技能 ${widget.skill.id} 软解起播失败：$e',
        skillId: widget.skill.id,
        stage: 'mpv_play',
      );
      _fallbackToPlaceholder();
    }
  }

  void _onSoftTick() {
    final soft = _soft;
    if (soft == null) return;
    if (soft.hasError) {
      _unavailable = _SkillUnavailable.playbackFailed;
      PetSkillVideoLoader.reportFailure(
        '技能 ${widget.skill.id} libmpv 播放出错（${soft.errorDescription}）',
        skillId: widget.skill.id,
        stage: 'mpv_error',
      );
      _fallbackToPlaceholder();
      return;
    }
    if (!_loading &&
        (soft.isCompleted ||
            (soft.duration > Duration.zero && soft.position >= soft.duration))) {
      _finish();
    }
  }

  /// 接上控制器并起播。[playbackFailureIsReal] 只在工厂路径传 false：
  /// 假控制器在 `flutter test` 里 `initialize()` 可能同步抛（平台实现缺失），
  /// 那不是「视频真的取不回来」，文案仍按已登记档处理 —— 与改造前逐字相同。
  Future<void> _startController(
    VideoPlayerController controller, {
    required bool playbackFailureIsReal,
  }) async {
    _controller = controller;
    controller.addListener(_onVideoTick);
    try {
      // [PetSkillVideoLoader.load] 的三条路都已 initialize 过一次；
      // video_player 2.14 的 initialize() 每次都新建 ExoPlayer 实例，
      // 再调一次会留下一个永不 dispose 的解码器，连播几招就把容器里的
      // MediaCodec 资源占满（表现为「有时能播、有时 Source error」）。
      if (!controller.value.isInitialized) {
        await controller.initialize();
      }
      if (!mounted) {
        _disposeController(controller);
        return;
      }
      if (controller.value.hasError) {
        throw StateError('video init error');
      }
      await controller.play();
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) {
        _disposeController(controller);
        return;
      }
      if (playbackFailureIsReal) {
        _unavailable = _SkillUnavailable.playbackFailed;
        // 播放层起播失败此前完全不上报，真机日志里只剩「后面全失败」却
        // 看不到任何原因；补上这一档，和 loader 的 cache_open/player_open 对齐。
        PetSkillVideoLoader.reportFailure(
          '技能 ${widget.skill.id} 起播失败（${controller.value.errorDescription ?? e}）',
          skillId: widget.skill.id,
          stage: 'play_start',
        );
      }
      _fallbackToPlaceholder();
    }
  }

  void _onVideoTick() {
    final controller = _controller;
    if (controller == null) return;
    final v = controller.value;
    if (v.hasError) {
      _unavailable = _SkillUnavailable.playbackFailed;
      PetSkillVideoLoader.reportFailure(
        '技能 ${widget.skill.id} 播放中解码出错（${v.errorDescription}）',
        skillId: widget.skill.id,
        stage: 'play_error',
      );
      _fallbackToPlaceholder();
      return;
    }
    if (!_loading &&
        (v.isCompleted ||
            (v.duration > Duration.zero && v.position >= v.duration))) {
      _finish();
    }
  }

  /// 视频播放/初始化失败：退回 2s 占位，不让画面空着或停在这一层。
  void _fallbackToPlaceholder() {
    if (!mounted || _videoFailed) return;
    final controller = _controller;
    final soft = _soft;
    _controller = null;
    _soft = null;
    _disposeController(controller);
    _disposeSoft(soft);
    setState(() {
      _videoFailed = true;
      _loading = false;
    });
  }

  /// 播完 / 跳过：只触发一次 onClose（父级会立刻卸载本层）。
  void _finish() {
    if (_closed) return;
    _closed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onClose();
    });
  }

  void _disposeController(VideoPlayerController? controller) {
    if (controller == null) return;
    controller.removeListener(_onVideoTick);
    SkillsPage._enqueueRelease(controller.dispose);
  }

  void _disposeSoft(PetSoftVideoPlayer? soft) {
    if (soft == null) return;
    soft.removeListener(_onSoftTick);
    SkillsPage._enqueueRelease(soft.release);
  }

  @override
  void dispose() {
    _disposeController(_controller);
    _disposeSoft(_soft);
    _controller = null;
    _soft = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (!_hasRegisteredVideo || _videoFailed) {
      return _PlaceholderPlayer(
        asset: widget.asset,
        skill: widget.skill,
        displayName: widget.displayName,
        // 清单里根本没这一招（`_videoFile == null`，`_initVideo` 已挡）——
        // 无论 `_unavailable` 停在什么初始档，
        // 这一招的真相都是「视频待导入」。只有**登记了却取不回来**时才看
        // `_unavailable`（notOnServer / playbackFailed）。
        unavailable: _hasRegisteredVideo
            ? _unavailable
            : _SkillUnavailable.notRegistered,
        onClose: widget.onClose,
      );
    }
    final soft = _soft;
    if (_loading || (controller == null && soft == null)) {
      return _buildLoading();
    }
    if (soft != null) return _buildSoftVideo(soft);
    if (!controller!.value.isInitialized) return _buildLoading();
    return _buildVideo(controller);
  }

  /// 已登记视频、但字节还没就位时的等待层：首次从服务端惰性下载会停在这一档，
  /// 缓存命中只短暂经过。文案是萌宠第一人称，不报招名、不露技术细节。
  Widget _buildLoading() => Container(
        color: PetTheme.stageScrim.withValues(alpha: 0.86),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: PetTheme.fishBlue),
            const SizedBox(height: 12),
            const Text('主人，我正在学习。',
                style: TextStyle(fontSize: PetType.label, color: Colors.white)),
          ],
        ),
      );

  Widget _buildVideo(VideoPlayerController controller) => _buildVideoFrame(
        VideoPlayer(controller),
        aspectRatio: controller.value.aspectRatio > 0
            ? controller.value.aspectRatio
            : 16 / 9,
        notifier: controller,
        isPlaying: () => controller.value.isPlaying,
        progress: () {
          final v = controller.value;
          final total = v.duration.inMilliseconds;
          return total <= 0
              ? 0.0
              : (v.position.inMilliseconds / total).clamp(0.0, 1.0);
        },
        togglePlay: () => controller.value.isPlaying
            ? controller.pause()
            : controller.play(),
      );

  Widget _buildSoftVideo(PetSoftVideoPlayer soft) => _buildVideoFrame(
        Video(
          controller: soft.videoController,
          controls: NoVideoControls,
          wakelock: false,
          pauseUponEnteringBackgroundMode: false,
        ),
        aspectRatio: 16 / 9,
        notifier: soft,
        isPlaying: () => soft.isPlaying,
        progress: () {
          final total = soft.duration.inMilliseconds;
          return total <= 0
              ? 0.0
              : (soft.position.inMilliseconds / total).clamp(0.0, 1.0);
        },
        togglePlay: () => soft.isPlaying ? soft.pause() : soft.play(),
      );

  /// 测试路径（video_player）与生产路径（libmpv）共用的播放卡片外观与交互。
  Widget _buildVideoFrame(
    Widget videoView, {
    required double aspectRatio,
    required Listenable notifier,
    required bool Function() isPlaying,
    required double Function() progress,
    required VoidCallback togglePlay,
  }) =>
      Container(
        color: PetTheme.stageScrim.withValues(alpha: 0.86),
        alignment: Alignment.center,
        child: Container(
          width: 330,
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [PetTheme.stageGradTop, PetTheme.stageGradBottom]),
            borderRadius: BorderRadius.circular(PetRadius.tray),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (widget.skill.isIce)
                    const Text('冰雪形态',
                        style: TextStyle(
                            fontSize: PetType.label,
                            color: PetTheme.stageIceText,
                            letterSpacing: 3)),
                  const Spacer(),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white70,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _finish,
                    icon: const Icon(Icons.skip_next_rounded, size: 18),
                    label: const Text('跳过', style: TextStyle(fontSize: PetType.caption)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(PetRadius.card),
                child: AspectRatio(
                  aspectRatio: aspectRatio,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      videoView,
                      // 暂停时的提示图标放在点击层下面：点在图标上也算点画面
                      ListenableBuilder(
                        listenable: notifier,
                        builder: (_, _) => isPlaying()
                            ? const SizedBox.shrink()
                            : const Icon(Icons.play_circle_fill_rounded,
                                size: 56, color: Colors.white70),
                      ),
                      // 点画面暂停/继续：不会出现「点了画面没反应」的错觉
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: togglePlay,
                        child: const SizedBox.expand(),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(widget.displayName,
                  style: const TextStyle(
                      fontSize: PetType.screenTitle,
                      fontWeight: FontWeight.w700,
                      color: Colors.white)),
              const SizedBox(height: 8),
              ListenableBuilder(
                listenable: notifier,
                builder: (_, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(PetRadius.bar),
                  child: LinearProgressIndicator(
                    value: progress(),
                    minHeight: 3,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation(PetTheme.fishBlue),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

/// §8.4 视频缺失兜底：不弹错误，降级为「形态立绘 + 招名台词 + 2s 假进度」
class _PlaceholderPlayer extends StatefulWidget {
  final String asset;
  final SkillDef skill;
  final String displayName;
  final _SkillUnavailable unavailable;
  final VoidCallback onClose;
  const _PlaceholderPlayer({
    required this.asset,
    required this.skill,
    required this.displayName,
    required this.unavailable,
    required this.onClose,
  });

  @override
  State<_PlaceholderPlayer> createState() => _PlaceholderPlayerState();
}

class _PlaceholderPlayerState extends State<_PlaceholderPlayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 2))..forward();
    _c.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        // 等本帧结束再改父级状态：系统「移除动画」开着时 forward() 会在
        // initState 里同步完成，直接回调会在 build 期间 markNeedsBuild，
        // 页面当场卡住（与 _FormTransition 同一条防护）。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onClose();
        });
      }
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
        color: PetTheme.stageScrim.withValues(alpha: 0.86),
        alignment: Alignment.center,
        child: Container(
          width: 300,
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [PetTheme.stageGradTop, PetTheme.stageGradBottom]),
            borderRadius: BorderRadius.circular(PetRadius.tray),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.skill.isIce)
                const Text('冰雪形态',
                    style: TextStyle(fontSize: PetType.label, color: PetTheme.stageIceText, letterSpacing: 3)),
              // 形态立绘缺失兜底（任务 #39）：播放窗里不能空一块
              Image(image: PetAssetImage(
                widget.asset), height: 150, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(Icons.pets_rounded,
                    size: 75, color: PetTheme.stageHintText)),
              const SizedBox(height: 8),
              Text(widget.displayName,
                  style: const TextStyle(
                      fontSize: PetType.screenTitle, fontWeight: FontWeight.w700, color: Colors.white)),
              const SizedBox(height: 6),
              Text(
                switch (widget.unavailable) {
                  _SkillUnavailable.notRegistered =>
                    '视频待导入 · 登记进素材清单就能播',
                  _SkillUnavailable.notOnServer =>
                    '视频还没上传 · 先用形态立绘占位演示',
                  _SkillUnavailable.playbackFailed =>
                    '视频暂时播放不了 · 先用形态立绘占位演示',
                },
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: PetType.caption, color: PetTheme.stageHintText, height: 1.6),
              ),
              const SizedBox(height: 12),
              AnimatedBuilder(
                animation: _c,
                builder: (_, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(PetRadius.bar),
                  child: LinearProgressIndicator(
                    value: _c.value,
                    minHeight: 3,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation(PetTheme.fishBlue),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

/// V2-001 / §8.4：播放结束的 0.6s 白闪形态过场，动画结束后回落宠物主页。
/// 只做表现层，不触碰视频素材（视频线仍冻结）与任何业务数值。
class _FormTransition extends StatefulWidget {
  final SkillDef skill;
  final String displayName;
  final VoidCallback onDone;
  const _FormTransition({
    required this.skill,
    required this.displayName,
    required this.onDone,
  });

  @override
  State<_FormTransition> createState() => _FormTransitionState();
}

class _FormTransitionState extends State<_FormTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _c.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        // 等本帧结束后再改导航栈，避免在 build 期间卸载自身
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onDone();
        });
      }
    });
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, _) {
              // 三角波 0 → 0.92 → 0，白闪不刺眼
              final a = ((1 - (2 * _c.value - 1).abs()) * 0.92).clamp(0.0, 1.0);
              return Container(
                color: Colors.white.withValues(alpha: a),
                alignment: Alignment.center,
                child: Opacity(
                  opacity: a,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(widget.skill.isIce ? '冰雪形态' : '基础形态',
                          style: const TextStyle(
                              fontSize: PetType.strong,
                              letterSpacing: 4,
                              fontWeight: FontWeight.w700,
                              color: PetTheme.iceAccent)),
                      const SizedBox(height: 8),
                      Text('「${widget.displayName}」演完啦',
                          style: const TextStyle(
                              fontSize: PetType.feature,
                              fontWeight: FontWeight.w700,
                              color: PetTheme.textMain)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
}
