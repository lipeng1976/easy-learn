import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../models/point_model.dart';
import '../models/read_aloud_model.dart';
import '../pet/publishers.dart';
import '../services/database_service.dart';
import '../services/read_aloud_audio_stub.dart'
    if (dart.library.io) '../services/read_aloud_audio_io.dart';
import '../services/read_aloud_recorder.dart';
import 'auth_controller.dart';
import 'point_controller.dart';

/// 朗读打卡的录音控制器。
///
/// ## 时长只认录音插件的实时流
///
/// 不用 `DateTime.now()` 自己算：切后台、锁屏、慢机重建都会让墙钟时间与
/// 实际录音长度对不上，而积分直接挂在时长上。`record` 7.x 没有 duration 流，
/// 所以退一步用 `Stopwatch` 从 start 计到 stop —— 页面没有暂停功能，
/// 墙钟与录音长度一致；start 失败时表不启，stop 时立即停表。
///
/// ## 权限被拒 = 整个动作作废
///
/// 不写记录、不发积分。留一条 0 秒的"已打卡"比什么都不做更糟 ——
/// 家长看到孩子"读了"，实际连麦克风都没开。
///
/// ## 上传失败 ≠ 打卡失败
///
/// 录音字节传不上去（弱网、存储没配、服务端 5xx）时**记录照常入库**，
/// 只是这条没有远程音频。理由：孩子确实读了那几分钟，那段证据不该因为
/// 传文件失败而作废；而家长端那一侧会明确显示「这次没有录音」。
/// 唯一的例外是权限/时长不足 —— 那说明录音本身没成立。
class ReadAloudController extends GetxController {
  ReadAloudController({
    DatabaseService? db,
    ReadAloudRecorder Function()? recorderFactory,
    Future<String?> Function()? pathProvider,
  })  : _db = db ?? DatabaseService.instance,
        _newRecorder = recorderFactory ?? RecordReadAloudRecorder.new,
        _preparePath = pathProvider ?? prepareReadAloudPath;

  final DatabaseService _db;

  /// 录音器与落盘路径都可注入 —— **只为判据存在**：三条失败路径
  /// （权限读不到 / start 抛错 / stop 抛错）只有真机上才会发生，
  /// 单元测试得能把它们重演一遍，否则改坏了也没人知道。
  final ReadAloudRecorder Function() _newRecorder;
  final Future<String?> Function() _preparePath;

  final recording = false.obs;
  final elapsedSec = 0.obs;
  final busy = false.obs;
  final subject = '英语'.obs;
  final materials = <ReadAloudMaterial>[].obs;
  final selectedMaterial = Rxn<ReadAloudMaterial>();
  final logs = <ReadAloudLog>[].obs;
  final error = ''.obs;

  /// 非错误但需要说明的事（例如「今天积分已满，记录已保存」）。
  final notice = ''.obs;

  /// 上一次打卡的录音没传上去 —— 界面据此提示「家长端这次听不到」。
  final audioUploadFailed = false.obs;

  /// 本次会话刚保存成功的朗读记录 id（空 = 还没完成打卡）。
  /// 页面据此挂出 [PetCheckInEmerge]，萌宠出来说鼓励的话。
  final lastSavedLogId = ''.obs;

  /// 刚保存那次的积分（展示用，以服务端返回为准）。
  final lastSavedPoints = 0.obs;

  /// 懒创建：`AudioRecorder()` 构造时就打平台通道，flutter test 里没有插件实现
  /// 会直接 MissingPluginException。只是渲染计划页上的入口卡不该碰录音硬件。
  ReadAloudRecorder? _recorder;
  ReadAloudRecorder get _rec => _recorder ??= _newRecorder();

  final Stopwatch _clock = Stopwatch();
  Timer? _tick;
  String? _audioPath;
  DateTime? _startedAt;

  /// true = 自己拿书读（没选 app 素材）。
  bool get isSelfRead => selectedMaterial.value == null;

  /// 家长端当前选中的孩子。null = 按登录身份（学生看自己）。
  ///
  /// 家长有多个孩子时必须显式传：服务端不传就是「所有可见孩子」，
  /// 两个孩子的记录混在一张列表里，方块上的次数会算成两个人的和。
  String? _viewStudentId;

  String get _studentId => _viewStudentId ??
      (Get.isRegistered<AuthController>()
          ? Get.find<AuthController>().currentUser.value?.id ?? ''
          : '');

  /// 换账号时清掉上一个学生的朗读记录与录音草稿。
  ///
  /// [_viewStudentId] 也必须清：它是家长端「当前看哪个孩子」的视图状态，
  /// 留着的话新账号的 `load()` 会继续按旧孩子 id 取记录。
  ///
  /// ⚠️ 刻意**不碰录音硬件**：`stop()` 是异步的（同步 try/catch 抓不住它的
  /// 异常），而且会把上一个人的音频真正写盘。登出会退出录音页、触发
  /// `onClose()`，那才是停录音的地方；这里只清 UI 状态与计时器。
  void resetForAccountSwitch() {
    _tick?.cancel();
    _clock.stop();
    _clock.reset();
    _viewStudentId = null;
    _audioPath = null;
    _startedAt = null;
    materials.clear();
    selectedMaterial.value = null;
    logs.clear();
    error.value = '';
    notice.value = '';
    audioUploadFailed.value = false;
    lastSavedLogId.value = '';
    lastSavedPoints.value = 0;
    recording.value = false;
    elapsedSec.value = 0;
    busy.value = false;
  }

  @override
  void onClose() {
    _tick?.cancel();
    _recorder?.dispose();
    super.onClose();
  }

  /// 载入素材与历史。ima 没开通 / 没素材时 [materials] 为空，界面显示"自己拿书读"，
  /// 不是报错 —— 可选能力没有时功能可缺、不可错。
  Future<void> load() async {
    error.value = '';
    notice.value = '';
    final sid = _studentId;
    if (sid.isEmpty) return;
    try {
      logs.value = await _db.queryReadAloudLogs(sid);
      final cloud = DatabaseService.cloud?.readAloud;
      if (cloud != null) {
        materials.value = await cloud.queryMaterials(subject.value);
      }
    } catch (e) {
      // 素材是可选能力：拉不到就当没有，不弹红条、不拖垮历史记录。
      debugPrint('[readAloud] 载入素材失败（按无素材处理）: $e');
    }
  }

  /// 家长端用：切到某个孩子，并只拉这个孩子的记录。
  ///
  /// 学生端不要调这个 —— 学生看自己，走 [load] 就够。
  Future<void> loadFor(String studentId) async {
    if (studentId.isEmpty) return;
    _viewStudentId = studentId;
    await load();
  }

  Future<void> switchSubject(String value) async {
    if (subject.value == value) return;
    subject.value = value;
    selectedMaterial.value = null;
    await load();
  }

  void selectMaterial(ReadAloudMaterial? m) => selectedMaterial.value = m;

  /// 读权限状态，**不抛**。`null` = 问不出来（通道异常 / 定制 ROM 直接拒）。
  ///
  /// record 的 `hasPermission()` 默认 `request: true`，第一次调用会弹系统授权框。
  /// 它自己也会抛，而页面 `await c.start()` 时没有 catch —— 异常飞进异步里没人接，
  /// 界面表现是「按钮点了没反应」，与「麦克风坏了」完全无法区分。
  Future<bool?> _requestPermission() async {
    try {
      return await _rec.hasPermission();
    } catch (e) {
      debugPrint('[readAloud] 读取录音权限失败: $e');
      error.value = '读不到麦克风权限状态（$e）。'
          '请到系统设置里确认「伴学·本机」允许录音后重试。';
      return null;
    }
  }

  /// 开始录音。失败时把原因写进 [error]、状态保持未录音 —— **不抛**，
  /// 因为页面是 `await start()`，抛出去就没人接了。
  Future<void> start() async {
    if (recording.value || busy.value) return;
    error.value = '';
    notice.value = '';
    audioUploadFailed.value = false;
    final sid = _studentId;
    if (sid.isEmpty) {
      error.value = '请先登录学生账号';
      return;
    }

    final hasPermission = await _requestPermission();
    // null = 连"有没有权限"都问不出来，原因已经写进 error，不再覆盖。
    if (hasPermission == null) return;
    if (!hasPermission) {
      error.value = '没有麦克风权限。请在系统设置里允许「伴学·本机」录音后重试。';
      return;
    }

    try {
      final target = await _preparePath();
      if (target == null) {
        error.value = '这台设备给不出录音存放位置（网页版不支持录音，请在手机 App 里朗读）。';
        return;
      }
      _audioPath = target;

      // 编码参数（aacLc / 48kbps / 单声道）在 `RecordReadAloudRecorder` 里，
      // 这里只说"录到哪"。
      await _rec.start(_audioPath!);
      _tick?.cancel();
      _clock
        ..reset()
        ..start();
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        elapsedSec.value = _clock.elapsed.inSeconds;
      });
      _startedAt = DateTime.now();
      elapsedSec.value = 0;
      recording.value = true;
      lastSavedLogId.value = '';
      lastSavedPoints.value = 0;
    } catch (e) {
      // 半途失败也要让硬件放手：有些机型 `start` 抛错时麦克风其实已经打开了。
      await _abort();
      error.value = '无法启动录音：$e';
      _audioPath = null;
    }
  }

  /// 停止录音并落一条打卡记录。
  ///
  /// 返回是否写入成功（false = 当日同素材已记过，或时长不足/权限失败）。
  Future<bool> stop() async {
    if (!recording.value) return false;
    busy.value = true;
    final stoppedAt = DateTime.now();
    try {
      // 先停再取路径：stop() 返回的是真正写盘的文件路径。
      //
      // ⚠️ `stop()` 自己也会抛（设备被别的应用抢走、容器层没有音频设备）。
      // 不接住的话 `recording` 永远停在 true、每秒的计时还在跑，按钮卡在
      // 「停止并打卡」—— 界面上看起来像还在录，实际麦克风早就没了。
      final String? finalPath;
      try {
        finalPath = await _rec.stop();
      } catch (e) {
        await _abort();
        error.value = '停止录音失败：$e。这次没有生成打卡记录，请重新开始朗读。';
        return false;
      }
      _tick?.cancel();
      _tick = null;
      _clock.stop();
      recording.value = false;

      // 停表后以 Stopwatch 为准，不依赖最后一帧 Timer 是否刚好触发。
      final durationSec = _clock.elapsed.inSeconds;
      if (durationSec <= 0 || finalPath == null) {
        // 分开说：一句"时长不足"会把"根本没拿到文件"也盖成时长问题。
        error.value = finalPath == null
            ? '没有拿到录音文件，这次没有打卡。'
            : '录音时长不足 1 秒，没有生成打卡记录。';
        return false;
      }
      _audioPath = finalPath;

      final sid = _studentId;
      final material = selectedMaterial.value;
      final materialId = material?.id ?? '';
      final dedupe = ReadAloudLog.buildDedupeKey(
        studentId: sid,
        submittedAt: stoppedAt,
        subject: subject.value,
        materialId: materialId,
      );

      // 先传字节再写记录：audioKey 要一起入库，事后补写只能走 update，
      // 而 update 会把「这条记录不可改」的约束一起打开。
      // 传不上去不抛 —— 只是这条没有远程音频。
      final remoteKey = await _uploadAudio(finalPath, sid);

      // 基础分取家长设置；阶梯倍数是单点常量。封顶在客户端只是一次预期计算，
      // 真正的裁决在服务端（两台设备同时打卡时，各自算的剩余额度都会乐观）。
      final basePoints = await _basePointsFor(sid);
      final rawPoints = readAloudPoints(durationSec, basePoints);
      final points = _cappedPoints(rawPoints, sid, stoppedAt);

      final log = ReadAloudLog(
        id: 'ra_${DateTime.now().microsecondsSinceEpoch}',
        studentId: sid,
        subject: subject.value,
        materialType: material == null ? 'self' : 'app',
        materialId: materialId,
        materialTitle: material?.title ?? '自备素材',
        durationSec: durationSec,
        audioPath: _audioPath ?? '',
        remoteKey: remoteKey,
        basePoints: basePoints,
        points: points,
        startedAt: (_startedAt ?? stoppedAt).toIso8601String(),
        submittedAt: stoppedAt.toIso8601String(),
        dedupeKey: dedupe,
      );

      final result = await _db.saveReadAloudLog(log);
      if (!result.saved) {
        error.value = '这次打卡没保存成功，请检查网络后重试。';
        await load();
        return false;
      }

      // **以服务端返回的分为准**：它做过当日封顶，本地算的只是预期值。
      final granted = result.points;
      if (granted > 0) {
        await _points.award(
          action: PointAction.readAloud,
          studentId: sid,
          reason: '朗读打卡 ${log.durationLabel} · ${log.materialTitle}',
          idempotencyKey: 'readAloud:$dedupe',
          refType: 'readAloud',
          refId: log.id,
          createdBy: sid,
          pointsOverride: granted,
        );
      } else if (rawPoints > 0) {
        notice.value =
            '今天的朗读积分已满（$kReadAloudDailyCap 分），这次记录已保存，但没有加分。';
      }
      await load();
      // 朗读打卡完成 → 萌宠出来鼓励（不判对错，一律鼓励）。先发事件让
      // 气泡台词与 lastCheckinQuizId 就位，再暴露 id 让页面挂出浮层。
      publishReadAloudCheckInEvent(logId: log.id);
      lastSavedPoints.value = granted;
      lastSavedLogId.value = log.id;
      return true;
    } catch (e) {
      error.value = '保存打卡失败：$e';
      return false;
    } finally {
      busy.value = false;
      elapsedSec.value = 0;
    }
  }

  /// 放弃这次录音：停硬件、删半截文件、**不写记录也不发分**。
  ///
  /// 给「录音中离开页面」用。控制器是 `Get.put` 放着的常驻实例，路由 pop
  /// 不会触发 `onClose`，所以没有这一步时人已经回到计划页了、麦克风还在录，
  /// 计时也还在涨 —— 手机状态栏上的麦克风标记会一直亮着。
  Future<void> cancel() async {
    if (!recording.value) return;
    final path = _audioPath;
    await _abort();
    _audioPath = null;
    if (path != null) await deleteAudioFile(path);
  }

  /// 停表 + 关状态 + 让硬件放手。任何一步失败都不抛。
  Future<void> _abort() async {
    _tick?.cancel();
    _tick = null;
    _clock.stop();
    recording.value = false;
    elapsedSec.value = 0;
    // 还没建过就不必为一个"取消"去构造录音器。
    final recorder = _recorder;
    if (recorder == null) return;
    try {
      await recorder.cancel();
    } catch (e) {
      debugPrint('[readAloud] 取消录音失败（硬件可能已经放手）: $e');
    }
  }

  /// 今天朗读还能给多少分。
  ///
  /// 只是**预期值**：服务端会按自己的统计复算（同一时间两台设备各读一段时，
  /// 两边看到的剩余额度都是乐观的）。界面据此提示「还能拿多少」，
  /// 真正入账的数以写接口返回的 `points` 为准。
  int _cappedPoints(int raw, String studentId, DateTime day) {
    if (raw <= 0) return 0;
    var used = 0;
    for (final log in logs) {
      if (log.studentId != studentId) continue;
      if (!_isSameLocalDay(log.submittedAt, day)) continue;
      used += log.points;
    }
    return readAloudCappedPoints(raw, used);
  }

  /// 时间串可能是本地 ISO 也可能是服务端的 UTC（带 `Z`），统一转本地再比。
  static bool _isSameLocalDay(String raw, DateTime day) {
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return false;
    final local = parsed.toLocal();
    return local.year == day.year &&
        local.month == day.month &&
        local.day == day.day;
  }

  /// 删除一条记录，并把这一笔积分冲抵回去。
  ///
  /// 返回 `null` = 成功；否则是可以直接展示给用户的原因。
  ///
  /// 顺序：先删记录再冲积分。反过来（先冲分、删除失败）会让孩子的分少了
  /// 而记录还在，家长看到的是「读过了却没给分」—— 前者只是分可能多留一会儿。
  Future<String?> deleteLog(ReadAloudLog log) async {
    if (busy.value) return '正在处理上一条操作，请稍候。';
    busy.value = true;
    try {
      final ok = await _db.deleteReadAloudLog(log.id);
      if (!ok) return '这条记录可能已经被删掉了，刷新看看。';

      // 没发过分（未达阶梯 / 当日封顶）就没有可冲抵的流水。
      if (log.points > 0 && log.dedupeKey.isNotEmpty) {
        await _points.revoke(
          studentId: log.studentId,
          idempotencyKey: 'readAloud:${log.dedupeKey}',
          reason: '删除朗读记录',
        );
      }
      await load();
      return null;
    } catch (e) {
      return '删除失败：$e';
    } finally {
      busy.value = false;
    }
  }

  /// 取一段记录的音频道具：**先本地，后服务端**。
  ///
  /// 学生自己那台设备上文件还在时直接读盘 —— 不花流量、断网也能听。
  /// 家长端没有本地文件（`audioPath` 是空串），于是走带票的
  /// `GET /data/read-aloud/audio?id=`，可见范围由服务端 RLS 决定。
  /// 两处都拿不到就返回 null，播放器会如实说「这段听不了」。
  Future<Uint8List?> loadAudioBytes(ReadAloudLog log) async {
    final local = await readAudioFileBytes(log.audioPath);
    if (local != null && local.isNotEmpty) return local;
    if (log.remoteKey.isEmpty) return null;
    return _db.downloadReadAloudAudio(log.id);
  }

  /// 上传录音；任何失败都只记日志并置 [audioUploadFailed]，**不抛**。
  Future<String> _uploadAudio(String filePath, String studentId) async {
    try {
      final bytes = await readAudioFileBytes(filePath);
      if (bytes == null || bytes.isEmpty) {
        audioUploadFailed.value = true;
        return '';
      }
      final key = await _db.uploadReadAloudAudio(
        studentId: studentId,
        bytes: bytes,
        mimeType: kReadAloudAudioMime,
      );
      if (key.isEmpty) audioUploadFailed.value = true;
      return key;
    } catch (e) {
      debugPrint('[readAloud] 上传录音失败（记录照常保存）: $e');
      audioUploadFailed.value = true;
      return '';
    }
  }

  Future<int> _basePointsFor(String studentId) async {
    try {
      final rule = await _db.queryPointRules(studentId);
      for (final r in rule) {
        if (r.action == PointAction.readAloud) return r.points;
      }
    } catch (_) {
      // 读不到配置就用默认值，不因为家长设置页的异常挡住打卡。
    }
    return PointAction.readAloud.defaultPoints;
  }

  PointController get _points => Get.isRegistered<PointController>()
      ? Get.find<PointController>()
      : Get.put(PointController());
}
