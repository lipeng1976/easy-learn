import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:record/record.dart';

import '../models/point_model.dart';
import '../models/read_aloud_model.dart';
import '../services/database_service.dart';
import '../services/read_aloud_audio_stub.dart'
    if (dart.library.io) '../services/read_aloud_audio_io.dart';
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
  ReadAloudController({DatabaseService? db}) : _db = db ?? DatabaseService.instance;

  final DatabaseService _db;

  final recording = false.obs;
  final elapsedSec = 0.obs;
  final busy = false.obs;
  final subject = '英语'.obs;
  final materials = <ReadAloudMaterial>[].obs;
  final selectedMaterial = Rxn<ReadAloudMaterial>();
  final logs = <ReadAloudLog>[].obs;
  final error = ''.obs;

  /// 上一次打卡的录音没传上去 —— 界面据此提示「家长端这次听不到」。
  final audioUploadFailed = false.obs;

  /// 懒创建：`AudioRecorder()` 构造时就打平台通道，flutter test 里没有插件实现
  /// 会直接 MissingPluginException。只是渲染计划页上的入口卡不该碰录音硬件。
  AudioRecorder? _recorder;
  AudioRecorder get _rec => _recorder ??= AudioRecorder();

  final Stopwatch _clock = Stopwatch();
  Timer? _tick;
  String? _audioPath;
  DateTime? _startedAt;

  /// true = 自己拿书读（没选 app 素材）。
  bool get isSelfRead => selectedMaterial.value == null;

  String get _studentId => Get.isRegistered<AuthController>()
      ? Get.find<AuthController>().currentUser.value?.id ?? ''
      : '';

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

  Future<void> switchSubject(String value) async {
    if (subject.value == value) return;
    subject.value = value;
    selectedMaterial.value = null;
    await load();
  }

  void selectMaterial(ReadAloudMaterial? m) => selectedMaterial.value = m;

  /// 开始录音。权限被拒时抛可读错误，调用方弹提示；状态保持未录音。
  Future<void> start() async {
    if (recording.value || busy.value) return;
    error.value = '';
    audioUploadFailed.value = false;
    final sid = _studentId;
    if (sid.isEmpty) {
      error.value = '请先登录学生账号';
      return;
    }

    final hasPermission = await _rec.hasPermission();
    if (!hasPermission) {
      error.value = '没有麦克风权限。请在系统设置里允许「伴学·本机」录音后重试。';
      return;
    }

    try {
      final target = await prepareReadAloudPath();
      if (target == null) {
        error.value = '这台设备给不出录音存放位置（网页版不支持录音，请在手机 App 里朗读）。';
        return;
      }
      _audioPath = target;

      await _rec.start(
        // 语音档：单声道 48kbps。默认码率下一段 10 分钟的朗读接近 10MB，
        // 而本机 dev-server 的请求体上限是 12MB —— 越长的朗读越可能
        // 「录完了传不上去」。语音清晰度对朗读打卡足够。
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 48000,
          numChannels: 1,
        ),
        path: _audioPath!,
      );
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
    } catch (e) {
      _tick?.cancel();
      _tick = null;
      if (_clock.isRunning) _clock.stop();
      error.value = '无法启动录音：$e';
      _audioPath = null;
      recording.value = false;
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
      final finalPath = await _rec.stop();
      _tick?.cancel();
      _tick = null;
      _clock.stop();
      recording.value = false;

      // 停表后以 Stopwatch 为准，不依赖最后一帧 Timer 是否刚好触发。
      final durationSec = _clock.elapsed.inSeconds;
      if (durationSec <= 0 || finalPath == null) {
        error.value = '录音时长不足 1 秒，没有生成打卡记录。';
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

      // 基础分取家长设置；阶梯倍数是单点常量。
      final basePoints = await _basePointsFor(sid);
      final points = readAloudPoints(durationSec, basePoints);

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

      final saved = await _db.saveReadAloudLog(log);
      if (!saved) {
        error.value = '今天这篇素材已经打过卡了，换一篇或明天再来。';
        await load();
        return false;
      }

      if (points > 0) {
        // 幂等键用 dedupeKey：与记录的防刷键同源，重复发分也被账本挡住。
        await _points.award(
          action: PointAction.readAloud,
          studentId: sid,
          reason: '朗读打卡 ${log.durationLabel} · ${log.materialTitle}',
          idempotencyKey: 'readAloud:$dedupe',
          refType: 'readAloud',
          refId: log.id,
          createdBy: sid,
          pointsOverride: points,
        );
      }
      await load();
      return true;
    } catch (e) {
      error.value = '保存打卡失败：$e';
      return false;
    } finally {
      busy.value = false;
      elapsedSec.value = 0;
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
