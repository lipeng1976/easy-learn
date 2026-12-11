import 'dart:async';

import 'package:get/get.dart';

import '../services/server_tts.dart';
import 'dictation_runner.dart';

/// 听写播报控制器：把 [DictationRunner] 的决策接到定时器和服务端语音上。
///
/// 职责分界：
/// · **念哪个词** → [DictationRunner]（纯逻辑，判据直接驱动）
/// · **什么时候念** → 这里的 [Timer]
/// · **怎么出声** → [ServerTts]，与阅读打卡的「伴读」是同一套
///   （本机缓存 → 手机直连微软 → 网关兜底；服务端合成 + 独立 Audio 播放，
///   不依赖设备 TTS）。听写只是把每个词当成一段短文本按间隔交给它。
///
/// [speak] 是测试接缝：widget 测试里没有平台通道，注入假函数即可验证
/// 「暂停期间定时器不再念词」「恢复后接着念」，不需要真音频。
class DictationController extends GetxController {
  DictationController({
    this.intervalSeconds = 10,
    this.repeatCount = 1,
    this.repeatGap = const Duration(seconds: 1),
    this.speak,
  });

  /// 每个词之间的等待秒数。
  ///
  /// ⚠️ **可变**：页面改间隔时直接改这个值，不重建 controller。
  /// 曾经把间隔做成构造参数、改档就 `dispose()` 再新建 —— 那会在页面的
  /// `late final` 字段上二次赋值，抛 `LateInitializationError`，表现是
  /// 「点开始毫无反应、一点声音都没有」（2026-12-11 真机踩过）。
  /// 听写页与伴读共用 [ServerTts]，播报本身不依赖这个值。
  int intervalSeconds;

  /// 同一个词念几遍（1 遍或 2 遍）。可变，理由同上。
  int repeatCount;

  /// 同一个词「念完 → 停顿 → 再念」的那段停顿。产品口径 = 1 秒；
  /// 判据把它调成 0，免得测试真等一秒。
  final Duration repeatGap;

  /// 注入的播报函数。生产用 [ServerTts.speak]（服务端合成）。
  /// 签名 `(word, language) -> Future<void>`。
  final Future<void> Function(String word, String language)? speak;

  final runner = DictationRunner().obs;
  final _phase = DictationPhase.idle.obs;
  final _currentWord = ''.obs;
  final _reported = <String>[].obs;
  final _error = ''.obs;

  Timer? _timer;

  /// 播报序号：新词开念 / 暂停 / 停止 / 退出时 +1。
  ///
  /// 用来作废「上一个词还没念的第二遍」—— 否则暂停后定时器停了、重复读的
  /// 协程还在，孩子会在「已暂停」的界面上再听到一声。
  int _announceSeq = 0;

  DictationPhase get phase => _phase.value;
  String get currentWord => _currentWord.value;
  List<String> get reportedWords => List<String>.unmodifiable(_reported);
  String get error => _error.value;
  bool get isPlaying => _phase.value == DictationPhase.playing;
  bool get isPaused => _phase.value == DictationPhase.paused;
  bool get isFinished => _phase.value == DictationPhase.finished;

  @override
  void onClose() {
    _cleanup();
    super.onClose();
  }

  /// 页面直接 `new` 这个 controller（测试注入与生产页都是），
  /// 而 GetX 的 `dispose()` **不会**自动调 `onClose()` —— 只取消定时器的
  /// 那半边會漏。两处都走这里，退页不留下 periodic timer 和余音。
  @override
  void dispose() {
    _cleanup();
    super.dispose();
  }

  void _cleanup() {
    _announceSeq++;
    _timer?.cancel();
    _timer = null;
    // 退出页面就停掉正在播的音频，别让上一个词的余音留到下一页。
    unawaited(ServerTts.stop());
  }

  /// 开始听写。`language` 只认 en / zh —— 与 ServerTts 的闭集一致。
  ///
  /// 定时器在**开念第一个词的同时**起表：不同词之间的间隔按「第一遍」算
  /// （产品口径），重复读那几秒不占用间隔，也不会把间隔撑长。
  Future<void> start(List<String> words, String language) async {
    _timer?.cancel();
    _timer = null;
    _error.value = '';
    final r = DictationRunner(intervalSeconds: intervalSeconds);
    runner.value = r;
    final first = r.start(words);
    _sync();
    if (first == null) return;
    final opening = _announce(first, language, ++_announceSeq);
    _arm(language);
    await opening;
  }

  /// 暂停：停定时器 + 停音频；游标留在当前位置。
  void pause() {
    _announceSeq++;
    runner.value.pause();
    _timer?.cancel();
    _timer = null;
    _sync();
    unawaited(ServerTts.stop());
  }

  /// 提前结束（「结束听写」按钮）：停定时器与音频，把状态推到 finished，
  /// 让界面立刻出「本次已念词语」清单。
  ///
  /// 曾经按钮直接调 `runner.value.stop()`：runner 回 idle 但 [_phase] 没同步，
  /// 界面停在播报页、定时器也没取消，直到下一次 tick 才回选范围 —— 清单丢失。
  void finishEarly() {
    _announceSeq++;
    _timer?.cancel();
    _timer = null;
    runner.value.finish();
    _sync();
    unawaited(ServerTts.stop());
  }

  /// 退页停止：停定时器与音频，状态回 idle（清单保留）。
  void stop() {
    _announceSeq++;
    _timer?.cancel();
    _timer = null;
    runner.value.stop();
    _sync();
    unawaited(ServerTts.stop());
  }

  /// 恢复：从下一个词接着播，不重念、不跳词。
  Future<void> resume(String language) async {
    final r = runner.value;
    if (!r.isPaused) return;
    r.resume();
    _sync();
    _arm(language);
  }

  void _arm(String language) {
    _timer?.cancel();
    _timer = Timer.periodic(Duration(seconds: intervalSeconds), (_) {
      final next = runner.value.onTick();
      _sync();
      if (runner.value.isFinished) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      if (next != null) unawaited(_announce(next, language, ++_announceSeq));
    });
  }

  /// 念一个词。选了「念两遍」就念完、停 [repeatGap]、再念一遍。
  ///
  /// [seq] 与 [_announceSeq] 对不上 = 这一轮已被新词 / 暂停 / 结束作废，
  /// 立刻收手，不要在多念一遍。
  Future<void> _announce(String word, String language, int seq) async {
    _currentWord.value = word;
    final rounds = repeatCount < 1 ? 1 : repeatCount;
    for (var round = 0; round < rounds; round++) {
      if (seq != _announceSeq) return;
      await _speak(word, language);
      if (round == rounds - 1) return;
      // 「读完」才算数：speak 返回时只是开播，不等它念完就按固定秒数猜，
      // 第二遍会叠在第一遍上。测试注入的假播报没有播放器，直接跳过等待。
      if (speak == null) await ServerTts.waitForSpeechEnd();
      await Future<void>.delayed(repeatGap);
      if (seq != _announceSeq) return;
    }
  }

  Future<void> _speak(String word, String language) async {
    try {
      final fn = speak;
      if (fn != null) {
        await fn(word, language);
      } else {
        // 开播之后后台还在备剩下的词，可能轮到这个词时它还没落盘
        // （或者它那一轮失败过）：先补备再念。**绝不直接交给 speak** ——
        // 那样会走「直连失败退回 Qwen 女声」的降级链，一节课又混音色。
        await ServerTts.ensureWordPrepared(word, language);
        await ServerTts.speak(word, language: language);
      }
    } catch (e) {
      // 播报失败不静默：显示一句人话，但听写仍可继续（学生可以等下一个词）。
      _error.value = '这个词没念出来，可以等下一个或重试';
    }
  }

  void _sync() {
    final r = runner.value;
    _phase.value = r.phase;
    _reported.value = r.reportedWords;
    if (r.isFinished) _currentWord.value = '';
  }
}
