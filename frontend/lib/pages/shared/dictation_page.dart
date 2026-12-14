import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/dictation_controller.dart';
import '../../controllers/dictation_runner.dart';
import '../../controllers/parent_controller.dart';
import '../../models/dictation_model.dart';
import '../../models/word_checkin.dart';
import '../../services/database_service.dart';
import '../../services/dictation_api.dart';
import '../../services/server_tts.dart';
import '../../services/word_api.dart';
import '../../design/tokens.dart';

/// 备词音频的注入点：`(词表, 语言, 进度回调) → 全部备好`。
///
/// 生产走 [ServerTts.prepareWords]（本机男声，播报期间不联网）；
/// widget 测试注入假实现，避免联网。
typedef DictationAudioPreparer = Future<void> Function(
  List<String> words,
  String language,
  void Function(int done, int total)? onProgress,
);

/// 听写页。家长与学生**同一个页面**：都由学生拿手机完成听写，
/// 家长只是同样能进这个页面选范围（口径一致、权限由 RLS 定）。
///
/// ## 三段式
/// ① 选范围：语文选第几课 / 英语选词书 + Unit + From–To + 间隔
/// ② 播报中：**不显示当前词**（显示了就不需要听），只报序号与进度，
///    暂停 / 继续 / 提前结束。词由服务端合成语音念出来，不依赖设备 TTS。
/// ③ 结束：按播报顺序列出已念词语，**不标对错** —— 学生自己对纸面答案。
///
/// ## 点开始时先备齐语音
///
/// 逐个词临时合成会让音色忽男忽女（直连失败就退回云端女声），
/// 且第一个词常因冷启动连接慢而「半天没声」。所以点开始后先把整份词单
/// 合成到本机（按钮上显示进度），再交给 [DictationController] 按间隔念。
///
/// ## 依赖注入
/// [repository] / [wordRepository] / [studentId] / [controller] / [prepareAudio]
/// 只为测试；线上分别走 [DatabaseService.dictation]、[DatabaseService.word]、
/// 角色解析、新建 [DictationController]、[ServerTts.prepareWords]。
class DictationPage extends StatefulWidget {
  const DictationPage({
    super.key,
    this.repository,
    this.wordRepository,
    this.studentId,
    this.controller,
    this.prepareAudio,
  });

  final DictationRepository? repository;
  final WordRepository? wordRepository;
  final String? studentId;
  final DictationController? controller;
  final DictationAudioPreparer? prepareAudio;

  @override
  State<DictationPage> createState() => _DictationPageState();
}

class _DictationPageState extends State<DictationPage> {
  late final DictationRepository _repo = widget.repository ?? DatabaseService.dictation;
  late final WordRepository _wordRepo = widget.wordRepository ?? DatabaseService.word;

  /// 备词音频：默认本机男声直连，一次备齐（见 [ServerTts.prepareWords]）。
  late final DictationAudioPreparer _prepareAudio = widget.prepareAudio ??
      (words, language, onProgress) => ServerTts.prepareWords(
            words,
            language: language,
            onProgress: onProgress,
          );

  String _studentId = '';
  String _subject = 'chinese';
  int _interval = 10;

  /// 同一个词念几遍。1 = 一遍（默认），2 = 念完停 1 秒再念一次。
  int _repeat = 1;

  // 语文
  List<DictationLesson> _lessons = const [];
  int? _unitNo;
  final String _bookKey = 'chinese-g7-shang';

  // 英语：公共词表库里按学生档案年级选一本，不再要求家长先导入。
  List<WordAvailableBook> _books = const [];
  String _mediaId = '';
  // 0 是「没选」的哨兵：Unit 0 = 词表第一个单元，From/To 0 = 整单元两端。
  // 用 0 而不是 null，是为了下拉永远有个可回退的「不限」项。
  int _unitOrder = 0;
  int _fromNo = 0;
  int _toNo = 0;

  DictationWordSet? _wordSet;

  /// 预览阶段的词表副本：可改 / 删 / 增。控制器持有文本，点开始时才读取。
  final List<TextEditingController> _wordControllers = <TextEditingController>[];
  String _message = '';
  bool _loading = false;

  /// 正在把这批词的语音备到本机。备齐**前几个**就开播，其余后台继续备。
  bool _preparingAudio = false;
  int _preparedDone = 0;
  int _preparedTotal = 0;

  /// 前几个词备好就够开播了。
  ///
  /// 词一多（整单元 + 词组）逐个合成要几十秒，全部备完再开播等于让人对着
  /// 「正在准备语音」干等。备够这一批就进听写，剩下的在后台补齐；播到还没
  /// 备好的词时，controller 会先补备那个词再念（见 `ServerTts.ensureWordPrepared`），
  /// 所以不会退回云端女声。
  static const int _readyBatch = 5;

  String _prewarmError = '';

  /// 「前 N 个已备好」的闸门。用 Completer 而不是轮询：widget 测试里
  /// `Future.delayed` 的轮询会让 pumpAndSettle 停在 pending timer 上。
  Completer<void>? _firstWordsGate;
  int _firstWordsNeed = 0;

  /// 后台备词。预览一出现就跑起来：新进程第一次直连要先做 DNS / TLS
  /// （本机实测 16.5 秒，之后每个词约 1 秒），让「看词表」的时间把它吃掉，
  /// 孩子点开始时通常已经备好，不会对着「正在准备语音」干等。
  Future<void>? _prewarmFuture;
  String _prewarmKey = '';

  /// 播报与 伴读 共用同一套 [DictationController] → `ServerTts`（服务端合成 +
  /// just_audio 播放），不依赖设备 TTS。
  ///
  /// 不能是 `late final`：改间隔曾在这里重建 controller，二次赋值会抛
  /// `LateInitializationError`，页面看起来「点了开始毫无反应、一点声音都没有」。
  /// 现在间隔改的是 controller 的可变字段，不再重建（2026-12-11 真机踩过）。
  late DictationController _c;

  @override
  void initState() {
    super.initState();
    _c = widget.controller ?? DictationController(intervalSeconds: _interval);
    // 播报中途的失败（播放器被系统打断等）没有 await 可以接，
    // 与阅读页伴读同一条通道：读完就清，不留旧错给下一页。
    ServerTts.error.addListener(_onTtsError);
    _resolveStudent();
    _loadScope();
  }

  /// 与伴读同一条提示：只换标题，措辞沿用服务端给的那句人话。
  void _onTtsError() {
    final message = ServerTts.error.value;
    if (message == null || message.isEmpty) return;
    ServerTts.error.value = null;
    if (!mounted) return;
    Get.snackbar('听写提示', message, snackPosition: SnackPosition.BOTTOM);
  }

  @override
  void dispose() {
    for (final c in _wordControllers) {
      c.dispose();
    }
    _wordControllers.clear();
    ServerTts.error.removeListener(_onTtsError);
    if (widget.controller == null) _c.dispose();
    super.dispose();
  }

  String _resolveStudent() {
    final injected = widget.studentId;
    if (injected != null && injected.isNotEmpty) {
      _studentId = injected;
      return _studentId;
    }
    final auth = Get.isRegistered<AuthController>() ? Get.find<AuthController>() : null;
    final role = auth?.currentUser.value?.role ?? 'student';
    if (role == 'parent' && Get.isRegistered<ParentController>()) {
      _studentId = Get.find<ParentController>().selectedStudentId.value;
    } else {
      _studentId = auth?.currentUser.value?.id ?? '';
    }
    return _studentId;
  }

  Future<void> _loadScope() async {
    setState(() => _loading = true);
    try {
      final lessons = await _repo.listChineseLessons(_bookKey);
      final shared = await _wordRepo.listSharedBooks(_studentId);
      if (!mounted) return;
      setState(() {
        _lessons = lessons;
        _books = shared.books;
        // 公共词表按孩子年级只给几本；默认选第一本，少一次无谓的下拉。
        if (_mediaId.isEmpty && shared.books.isNotEmpty) {
          _mediaId = shared.books.first.mediaId;
        }
      });
      // 直接进英语时，范围要立刻可选（Unit 下拉的数据来自这一次请求）。
      if (_subject == 'english' && _mediaId.isNotEmpty && _wordSet == null) {
        await _prepareEnglish();
      }
    } catch (_) {
      // 可选能力规矩：取范围失败不弹红条，只是列表空、入口还在。
      if (mounted) setState(() => _message = '暂时取不到听写范围，稍后再试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _prepare() async {
    if (_subject == 'chinese') return _prepareChinese();
    return _prepareEnglish();
  }

  Future<void> _prepareChinese() async {
    setState(() {
      _message = '';
      _loading = true;
    });
    try {
      final set = await _repo.listChineseWords(
        bookKey: _bookKey,
        unitNo: _unitNo ?? 0,
      );
      if (!mounted) return;
      if (!set.available || set.words.isEmpty) {
        _resetDraft();
        setState(() {
          _wordSet = null;
          _message = '这一课还没有收录词语';
        });
        return;
      }
      _resetDraft();
      for (final word in set.words) {
        _wordControllers.add(TextEditingController(text: word.word));
      }
      setState(() => _wordSet = set);
      _backgroundPrewarm();
    } catch (_) {
      if (mounted) setState(() => _message = '取词失败，请稍后再试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 英语取**整单元**的词：既用来填 From / To 两个下拉，也是播报词的上界。
  /// 范围只在本地切片，换 From / To 不再发请求。
  Future<void> _prepareEnglish() async {
    if (_mediaId.isEmpty) {
      setState(() {
        _wordSet = null;
        _message = '公共词表暂不可用，或当前年级没有可选词表';
      });
      return;
    }
    setState(() {
      _message = '';
      _loading = true;
    });
    try {
      final set = await _repo.listEnglishWords(
        studentId: _studentId,
        mediaId: _mediaId,
        unitOrder: _unitOrder == 0 ? null : _unitOrder,
      );
      if (!mounted) return;
      if (!set.available || set.words.isEmpty) {
        _resetDraft();
        setState(() {
          _wordSet = set.units.isEmpty ? null : set;
          _message = '公共词表暂不可用，或这个 Unit 没有词';
        });
        return;
      }
      // 服务端可能把「没选 Unit」解析成第一个单元，以返回值为准。
      _unitOrder = set.unitOrder;
      setState(() => _wordSet = set);
      _applyEnglishRange();
    } catch (_) {
      if (mounted) setState(() => _message = '取词失败，请稍后再试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 按当前 From / To 从整单元里切片，重建预览词表（可改可删）。
  void _applyEnglishRange() {
    final set = _wordSet;
    if (set == null || set.subject != 'english') return;
    final picked = set.slice(
      from: _fromNo == 0 ? null : _fromNo,
      to: _toNo == 0 ? null : _toNo,
    );
    _resetDraft();
    for (final word in picked) {
      _wordControllers.add(TextEditingController(text: word.word));
    }
    setState(() {});
    _backgroundPrewarm();
  }

  /// 选 From 时若 To 落在它前面，把 To 退回「到最后一个词」，避免空范围。
  void _pickFrom(int? sortNo) {
    final value = sortNo ?? 0;
    _fromNo = value;
    if (value > 0 && _toNo > 0 && _toNo < value) _toNo = 0;
    _applyEnglishRange();
  }

  /// 选 To 时若 From 落在它后面，把 From 退回「从第一个词起」。
  void _pickTo(int? sortNo) {
    final value = sortNo ?? 0;
    _toNo = value;
    if (value > 0 && _fromNo > 0 && value < _fromNo) _fromNo = 0;
    _applyEnglishRange();
  }

  void _resetDraft() {
    for (final c in _wordControllers) {
      c.dispose();
    }
    _wordControllers.clear();
  }

  /// 预览里的「重选」：把已取到的词表连同编辑内容一起丢掉，回到选范围。
  void _reselect() {
    _resetDraft();
    setState(() {
      _wordSet = null;
      _message = '';
    });
  }

  /// 点开始时读控制器里的当前文本：改过 / 删过 / 新加的都算，空行不算。
  List<String> _currentWords() => _wordControllers
      .map((c) => c.text.trim())
      .where((word) => word.isNotEmpty)
      .toList();

  /// 同一份词单只备一次：预览时开的那次直接复用，不重复连微软。
  ///
  /// 失败时把 future 清掉 —— 否则「再试一次」会立刻拿到同一个失败结果，
  /// 按钮看起来像点了没反应。
  Future<void> _ensurePrewarm(List<String> words, String language) {
    final key = '$language|${words.join('\u0001')}';
    final existing = _prewarmFuture;
    if (existing != null && key == _prewarmKey) return existing;

    _prewarmKey = key;
    _prewarmError = '';
    _preparedDone = 0;
    _preparedTotal = words.length;
    final future = _prepareAudio(words, language, (done, total) {
      if (!mounted) return;
      // 只更新计数，不在这里改按钮文案：轮到的词备好就放行，不阻塞后台。
      setState(() {
        _preparedDone = done;
        _preparedTotal = total;
      });
      _checkFirstWords();
    });
    _prewarmFuture = future;
    future.then<void>(
      (_) => _checkFirstWords(),
      onError: (Object cause) {
        _prewarmError =
            cause is ServerTtsException ? cause.message : '';
        if (identical(_prewarmFuture, future)) _prewarmFuture = null;
        _failFirstWords(cause);
      },
    );
    return future;
  }

  /// 前 N 个词备齐了吗？齐了就放行。
  void _checkFirstWords() {
    final gate = _firstWordsGate;
    if (gate == null || gate.isCompleted) return;
    if (_preparedDone >= _firstWordsNeed) gate.complete();
  }

  void _failFirstWords(Object cause) {
    final gate = _firstWordsGate;
    if (gate != null && !gate.isCompleted) gate.completeError(cause);
  }

  /// 预览一出来就后台备词。失败静默 —— 点开始那次会带着进度再试一遍。
  void _backgroundPrewarm() {
    final words = _currentWords();
    if (words.isEmpty) return;
    unawaited(
      _ensurePrewarm(words, _subject == 'chinese' ? 'zh' : 'en')
          .catchError((Object _) {}),
    );
  }

  Future<void> _start() async {
    if (_wordSet == null || _preparingAudio) return;
    final words = _currentWords();
    if (words.isEmpty) return;
    final language = _subject == 'chinese' ? 'zh' : 'en';
    // 间隔与遍数都是可变字段：直接改，不重建 controller。
    // 重建会 dispose 掉注入的 speak 接缝、也会在 `late final` 上二次赋值
    // 抛 LateInitializationError（表现为点开始毫无反应、完全没声音）。
    _c.intervalSeconds = _interval;
    _c.repeatCount = _repeat;

    // 前 5 个词备好就开播，剩下的由后台那轮继续备（词多时别让人干等）。
    final need = words.length < _readyBatch ? words.length : _readyBatch;
    final gate = Completer<void>();
    _firstWordsGate = gate;
    _firstWordsNeed = need;
    setState(() {
      _preparingAudio = true;
      _message = '';
    });

    // 预览时那一轮先在跑：能复用就复用，不够就接着等它的进度。
    final prep = _ensurePrewarm(words, language);
    unawaited(prep.catchError((Object _) {}));
    _checkFirstWords();
    try {
      await gate.future.timeout(const Duration(seconds: 45));
    } on TimeoutException {
      if (mounted) setState(() => _message = '语音准备太慢，请检查网络后再试一次');
      return;
    } on ServerTtsException catch (e) {
      if (mounted) setState(() => _message = e.message);
      return;
    } catch (_) {
      if (mounted) {
        setState(() => _message = _prewarmError.isNotEmpty
            ? _prewarmError
            : '语音准备没成功，请稍后再试一次');
      }
      return;
    } finally {
      if (mounted) setState(() => _preparingAudio = false);
    }
    if (!mounted) return;
    unawaited(_c.start(words, language));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('听写'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            _c.stop();
            Get.back();
          },
        ),
      ),
      body: Obx(() {
        final phase = _c.phase;
        if (phase == DictationPhase.finished && _c.reportedWords.isNotEmpty) {
          return _buildResult();
        }
        if (_c.isPlaying || _c.isPaused) return _buildRunning(phase);
        return _buildSetup();
      }),
    );
  }

  /// ① 选范围。
  Widget _buildSetup() {
    final chineseSelected = _subject == 'chinese';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('听写', style: TextStyle(fontSize: AppType.headlineSize, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text('选好范围后点「开始听写」，App 依次念词，你在纸上写',
            style: TextStyle(fontSize: AppType.labelSize, color: AppColors.textMuted)),
        const SizedBox(height: 16),
        // 学科
        Row(
          children: [
            _subjectChip('语文', 'chinese', Icons.menu_book),
            const SizedBox(width: 8),
            _subjectChip('英语', 'english', Icons.abc),
          ],
        ),
        const SizedBox(height: 16),
        if (chineseSelected) _buildChineseScope() else _buildEnglishScope(),
        const SizedBox(height: 16),
        _buildInterval(),
        const SizedBox(height: 16),
        _buildRepeatCount(),
        if (_wordSet != null) ...[
          const SizedBox(height: 16),
          _buildWordPreview(),
        ],
        if (_message.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_message, style: const TextStyle(color: AppColors.warningText, fontSize: AppType.labelSize)),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            key: const Key('dictation_start'),
            onPressed: (_loading || _preparingAudio || _wordSet == null || _currentWords().isEmpty)
                ? null
                : _start,
            icon: Icon(_preparingAudio ? Icons.hourglass_top : Icons.play_arrow),
            label: Text(_preparingAudio
                ? '正在准备语音 $_preparedDone/$_preparedTotal'
                : _wordSet == null
                    ? '先选好范围'
                    : _currentWords().isEmpty
                        ? '先填好词语'
                        : '开始听写（${_currentWords().length} 词）'),
          ),
        ),
        if (_preparingAudio) ...[
          const SizedBox(height: 8),
          const Text(
            '前几个词备好就开播，其余在后台接着备；播报期间不会再联网换音色',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
          ),
        ],
        const SizedBox(height: 8),
        const Text(
          '听写结束会列出已念词语，自己对答案；App 不判分、不记对错',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
        ),
      ],
    );
  }

  Widget _subjectChip(String label, String value, IconData icon) => Expanded(
        child: InkWell(
          onTap: () {
            if (_subject == value) return;
            _resetDraft();
            setState(() {
              _subject = value;
              _wordSet = null;
              _message = '';
            });
            // 切到英语就先把整单元词拉回来 —— Unit / From / To 下拉要用它。
            if (value == 'english' && _mediaId.isNotEmpty) {
              unawaited(_prepareEnglish());
            }
          },
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: _subject == value
                  ? AppColors.primary.withValues(alpha: 0.1)
                  : Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: _subject == value ? AppColors.primary : AppColors.border,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18,
                    color: _subject == value ? AppColors.primary : AppColors.textMuted),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _subject == value ? AppColors.primary : AppColors.textMuted,
                )),
              ],
            ),
          ),
        ),
      );

  Widget _buildChineseScope() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('选课文', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (_lessons.isEmpty)
            const Text('暂没有可听写的课文', style: TextStyle(color: AppColors.textMuted))
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _lessons.map((l) => ChoiceChip(
                    label: Text('${l.unitNo} ${l.title}'),
                    selected: _unitNo == l.unitNo,
                    onSelected: (v) async {
                      if (!v) return;
                      _resetDraft();
                      setState(() {
                        _unitNo = l.unitNo;
                        _wordSet = null;
                      });
                      await _prepare();
                    },
                  )).toList(),
            ),
        ],
      );

  /// 英语选范围：词书 → Unit → From / To。
  ///
  /// From / To 都是**下拉选词**，不是填数字：选中 Unit 后 App 已拿到整单元
  /// 的词表，直接列出来让用户挑「从哪个词开始 / 到哪个词结束」。
  /// 两项都不选 = 整个 Unit（产品口径）。
  Widget _buildEnglishScope() {
    final set = _wordSet;
    final units = set?.units ?? const <DictationUnit>[];
    final words = set?.words ?? const <DictationWord>[];
    final selectedUnit = _unitOrder > 0
        ? _unitOrder
        : (units.isEmpty ? null : units.first.unitOrder);
    // To 只列 From 之后的词：选到前面的词会得到空范围。
    final toOptions = _fromNo > 0
        ? words.where((w) => w.sortNo >= _fromNo).toList()
        : words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('选词书', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (_books.isEmpty)
          const Text('公共词表暂不可用，或当前年级没有可选词表',
              style: TextStyle(color: AppColors.textMuted))
        else
          KeyedSubtree(
            key: const Key('dictation_book'),
            child: DropdownButtonFormField<String>(
              key: ValueKey('book_$_mediaId'),
              initialValue: _mediaId.isEmpty ? null : _mediaId,
              isExpanded: true,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              hint: const Text('选择公共词表'),
              items: _books.map((b) => DropdownMenuItem(
                    value: b.mediaId,
                    child: Text(b.title, overflow: TextOverflow.ellipsis),
                  )).toList(),
              onChanged: (v) {
                _resetDraft();
                setState(() {
                  _mediaId = v ?? '';
                  _unitOrder = 0;
                  _fromNo = 0;
                  _toNo = 0;
                  _wordSet = null;
                });
                unawaited(_prepareEnglish());
              },
            ),
          ),
        const SizedBox(height: 12),
        KeyedSubtree(
          key: const Key('dictation_unit'),
          child: DropdownButtonFormField<int>(
            key: ValueKey('unit_${_mediaId}_$selectedUnit'),
            initialValue: selectedUnit,
            isExpanded: true,
            decoration:
                const InputDecoration(labelText: 'Unit', border: OutlineInputBorder()),
            hint: const Text('Unit'),
            items: units
                .map((u) => DropdownMenuItem(
                      value: u.unitOrder,
                      child: Text(u.displayTitle, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: units.isEmpty ? null : (v) => _selectUnit(v ?? 0),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: KeyedSubtree(
                key: const Key('dictation_from'),
                child: DropdownButtonFormField<int>(
                  key: ValueKey('from_${selectedUnit}_$_fromNo'),
                  initialValue: _fromNo,
                  isExpanded: true,
                  decoration: const InputDecoration(
                      labelText: 'From（起始词）', border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem(value: 0, child: Text('从第一个词起')),
                    ...words.map((w) => DropdownMenuItem(
                          value: w.sortNo,
                          child: Text('${w.sortNo}. ${w.word}',
                              overflow: TextOverflow.ellipsis),
                        )),
                  ],
                  onChanged: words.isEmpty ? null : _pickFrom,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: KeyedSubtree(
                key: const Key('dictation_to'),
                child: DropdownButtonFormField<int>(
                  key: ValueKey('to_${selectedUnit}_${_fromNo}_$_toNo'),
                  initialValue: _toNo,
                  isExpanded: true,
                  decoration: const InputDecoration(
                      labelText: 'To（结束词）', border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem(value: 0, child: Text('到最后一个词')),
                    ...toOptions.map((w) => DropdownMenuItem(
                          value: w.sortNo,
                          child: Text('${w.sortNo}. ${w.word}',
                              overflow: TextOverflow.ellipsis),
                        )),
                  ],
                  onChanged: words.isEmpty ? null : _pickTo,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          words.isEmpty
              ? '不选 From / To 就是整个 Unit'
              : '本次范围：${_rangeHint(words)}；两项都不选 = 整个 Unit',
          style: const TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
        ),
      ],
    );
  }

  /// 换 Unit：重新取该单元全量词（From / To 复位为整单元两端）。
  void _selectUnit(int unitOrder) {
    _resetDraft();
    setState(() {
      _unitOrder = unitOrder;
      _fromNo = 0;
      _toNo = 0;
      _wordSet = null;
    });
    unawaited(_prepareEnglish());
  }

  String _rangeHint(List<DictationWord> words) {
    final picked = words.where((w) {
      if (_fromNo > 0 && w.sortNo < _fromNo) return false;
      if (_toNo > 0 && w.sortNo > _toNo) return false;
      return true;
    }).toList();
    if (picked.isEmpty) return '没有词';
    final first = picked.first;
    final last = picked.last;
    return '${first.sortNo}. ${first.word} → ${last.sortNo}. ${last.word}，共 ${picked.length} 词';
  }

  Widget _buildInterval() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('每个词间隔', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [5, 10, 15, 20].map((s) => ChoiceChip(
                  label: Text('$s 秒'),
                  selected: _interval == s,
                  onSelected: (v) => setState(() => _interval = s),
                )).toList(),
          ),
        ],
      );

  /// 同一个词念几遍。
  ///
  /// 「念两遍」= 第一遍念完 → 停 1 秒 → 再念一遍。**不同词之间的间隔仍按
  /// 上面选的秒数算第一遍**（定时器按固定间隔走，重复读不占用它）。
  Widget _buildRepeatCount() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('每个词念几遍', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [1, 2].map((n) => ChoiceChip(
                  key: Key('dictation_repeat_$n'),
                  label: Text('$n 遍'),
                  selected: _repeat == n,
                  onSelected: (v) => setState(() => _repeat = n),
                )).toList(),
          ),
          const SizedBox(height: 4),
          const Text(
            '念两遍：同一个词念完，停 1 秒再念一次；不同词之间的间隔仍按上面的秒数',
            style: TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
          ),
        ],
      );

  /// 取词后的预览：可改、可删、可加、可重选。点开始时这段整块消失，
  /// 播报页只剩进度 —— 避免「屏幕上有答案还听什么」。
  Widget _buildWordPreview() => Card(
        key: const Key('dictation_word_preview'),
        color: AppColors.card,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.edit_note, size: 18, color: AppColors.primary),
                  const SizedBox(width: 6),
                  const Text('找到的词语（可修改）',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(
                    key: const Key('dictation_reselect'),
                    tooltip: '重选',
                    icon: const Icon(Icons.refresh),
                    onPressed: _reselect,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text('确认无误再点开始；开始时词表会隐藏，App 依次念词。',
                  style: TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted)),
              const SizedBox(height: 8),
              ..._wordControllers.asMap().entries.map((entry) {
                final i = entry.key;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text('${i + 1}.', style: const TextStyle(fontSize: AppType.labelSize)),
                      ),
                      Expanded(
                        child: TextFormField(
                          key: Key('dictation_word_$i'),
                          controller: entry.value,
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      IconButton(
                        key: Key('dictation_delete_$i'),
                        tooltip: '删除这个词',
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () {
                          final removed = _wordControllers.removeAt(i);
                          setState(() => removed.dispose());
                        },
                      ),
                    ],
                  ),
                );
              }),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('dictation_add_word'),
                  onPressed: () {
                    setState(() => _wordControllers.add(TextEditingController()));
                  },
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('添加词语'),
                ),
              ),
            ],
          ),
        ),
      );

  /// ② 播报中：**不显示当前词**。
  Widget _buildRunning(DictationPhase phase) {
    final total = _c.runner.value.total;
    final done = _c.reportedWords.length;
    final progress = total == 0 ? 0.0 : done / total;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.hearing, size: 64, color: AppColors.primary),
            const SizedBox(height: 16),
            Text(
              phase == DictationPhase.paused ? '已暂停' : '正在听写',
              style: const TextStyle(fontSize: AppType.headlineSize, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text('第 $done / $total 个词', style: const TextStyle(fontSize: AppType.bodySize)),
            const SizedBox(height: 4),
            const Text('在纸上写下听到的词，屏幕不显示答案',
                style: TextStyle(fontSize: AppType.labelSize, color: AppColors.textMuted)),
            const SizedBox(height: 24),
            LinearProgressIndicator(value: progress),
            if (_c.error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(_c.error, style: const TextStyle(color: AppColors.dangerText, fontSize: AppType.labelSize)),
            ],
            const SizedBox(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (phase == DictationPhase.playing)
                  ElevatedButton.icon(
                    onPressed: () => _c.pause(),
                    icon: const Icon(Icons.pause),
                    label: const Text('暂停'),
                  )
                else
                  ElevatedButton.icon(
                    onPressed: () => unawaited(_c.resume(_subject == 'chinese' ? 'zh' : 'en')),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('继续'),
                  ),
                const SizedBox(width: 12),
                OutlinedButton(
                  key: const Key('dictation_finish_early'),
                  onPressed: () => _c.finishEarly(),
                  child: const Text('结束听写'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// ③ 结束清单：按播报顺序，无对错。
  Widget _buildResult() {
    final words = _c.reportedWords;
    final total = _c.runner.value.total;
    // 提前结束时清单只到「已念过的词」；不说清楚，学生会以为后面几个也念过，
    // 对着手写反而漏检查。
    final early = words.length < total;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Icon(Icons.check_circle, size: 56, color: AppColors.success),
        const SizedBox(height: 12),
        const Text('听写完成', textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppType.headlineSize, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('下面是刚才念过的词，按顺序排列。自己对纸面答案，App 不判分。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppType.labelSize, color: AppColors.textMuted)),
        const SizedBox(height: 6),
        // 总数放在这儿：学生对着手写检查时，先确认「是不是全在这儿了」，
        // 再逐条比。念 2 遍的词只出现一次，所以 N 恒等于词表长度。
        Text(
          '共 ${words.length} 个词',
          key: const Key('dictation_result_count'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w700),
        ),
        if (early) ...[
          const SizedBox(height: 4),
          Text(
            '提前结束：原计划 $total 个词，这次念了 ${words.length} 个，后面的没有念',
            key: const Key('dictation_result_early_hint'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
          ),
        ],
        const SizedBox(height: 20),
        ...words.asMap().entries.map((e) => Card(
              key: Key('dictation_result_word_${e.key}'),
              child: ListTile(
                leading: CircleAvatar(child: Text('${e.key + 1}')),
                title: Text(e.value, style: const TextStyle(fontSize: AppType.titleSize)),
              ),
            )),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => Get.back(),
            child: const Text('完成'),
          ),
        ),
      ],
    );
  }
}
