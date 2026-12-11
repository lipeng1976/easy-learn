/// 听写播报的纯逻辑状态机。
///
/// ## 为什么要单独一层，不写在 controller 里
///
/// 「暂停后再恢复，接着报、不跳词」这件事光看界面很难判对错：词都长得像，
/// 少念一个、重念一个、暂停期间偷偷往下走，肉眼看三遍也未必发现。
/// 所以把调度从 Timer 和 AudioPlayer 里剥出来 —— 这里只管「下一个该念第几个」，
/// 外层 controller 才去碰定时器和音频。判据直接驱动 [onTick] / [pause] /
/// [resume]，不依赖真机、不依赖网络，还原实现时恰好那几条变红。
///
/// ## 时序
///
/// ```
/// start()        → 立即念第 0 个（cursor=0）
/// 每隔 interval  → onTick()：念第 1、2 … 个
/// 念完最后一个   → 再等一个 interval 才 finished（最后一个词也要留书写时间）
/// pause()        → 冻结 cursor；定时器停
/// resume()       → 从 cursor+1 继续，不重念当前词、不跳词
/// ```
///
/// 结束清单 = [reportedWords]：**按播报顺序、只有词、没有对错标记**。
/// 判分拍板是「学生自己对答案」，App 不知道纸上写了什么，绝不猜对勾。
enum DictationPhase { idle, playing, paused, finished }

class DictationRunner {
  DictationRunner({this.intervalSeconds = 10});

  final int intervalSeconds;

  List<String> _words = const <String>[];
  int _cursor = -1;
  DictationPhase _phase = DictationPhase.idle;
  final List<String> _reported = <String>[];

  DictationPhase get phase => _phase;
  int get cursor => _cursor;
  bool get isPlaying => _phase == DictationPhase.playing;
  bool get isPaused => _phase == DictationPhase.paused;
  bool get isFinished => _phase == DictationPhase.finished;

  /// 已播报的词（顺序 = 播报顺序）。只读视图，外层不能改。
  List<String> get reportedWords => List<String>.unmodifiable(_reported);

  int get total => _words.length;

  /// 下一次 tick 是否会产生「念词」动作。
  /// 游标已经到最后一个词时，下一个 tick 只负责收尾（finished），不念词。
  bool get nextTickSpeaks =>
      _phase == DictationPhase.playing && _cursor + 1 < _words.length;

  /// 开始听写。返回**立即要念的词**（第 0 个）；空词表返回 null 且不进入 playing。
  String? start(List<String> words) {
    _words = List<String>.unmodifiable(words);
    _reported
      ..clear()
      ..addAll(const <String>[]);
    _cursor = -1;
    if (_words.isEmpty) {
      _phase = DictationPhase.finished;
      return null;
    }
    _phase = DictationPhase.playing;
    return _advance();
  }

  /// 定时器到点。
  /// - 还有下一个词 → 返回要念的词；
  /// - 已经念完最后一个 → 结束，返回 null，[isFinished] 变 true。
  /// 暂停 / 空闲 / 已结束时一律返回 null 且不改状态。
  String? onTick() {
    if (_phase != DictationPhase.playing) return null;
    return _advance();
  }

  String? _advance() {
    if (_cursor + 1 >= _words.length) {
      _phase = DictationPhase.finished;
      return null;
    }
    _cursor++;
    final word = _words[_cursor];
    _reported.add(word);
    return word;
  }

  /// 暂停：冻结进度。暂停期间 [onTick] 不推进。
  void pause() {
    if (_phase == DictationPhase.playing) _phase = DictationPhase.paused;
  }

  /// 恢复：接着念**下一个**词，不重念、不跳过。
  void resume() {
    if (_phase == DictationPhase.paused) _phase = DictationPhase.playing;
  }

  /// 中途停止（退出页面）。游标与清单保留。
  /// ⚠️ 与 [finish] 的区别：这里是「退页」，状态回 idle，界面回选范围。
  void stop() {
    if (_phase == DictationPhase.playing || _phase == DictationPhase.paused) {
      _phase = DictationPhase.idle;
    }
  }

  /// 提前结束（用户点「结束听写」）：进 finished，游标与清单保留。
  ///
  /// 必须走 finished 而不是 [stop] 的 idle —— 结束页由 `phase == finished`
  /// 驱动；回 idle 会让界面直接退回选范围，学生对着手写看不到刚念过的词。
  void finish() {
    if (_phase == DictationPhase.playing || _phase == DictationPhase.paused) {
      _phase = DictationPhase.finished;
    }
  }

  void reset() {
    _words = const <String>[];
    _reported.clear();
    _cursor = -1;
    _phase = DictationPhase.idle;
  }
}
