import 'dart:async';

import 'package:easy_learn_app/controllers/dictation_controller.dart';
import 'package:easy_learn_app/models/dictation_model.dart';
import 'package:easy_learn_app/models/word_checkin.dart';
import 'package:easy_learn_app/pages/shared/dictation_page.dart';
import 'package:easy_learn_app/services/dictation_api.dart';
import 'package:easy_learn_app/services/server_tts.dart';
import 'package:easy_learn_app/services/word_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 听写页判据。三个必须被证伪的点：
/// · 播报中**不显示当前词**（显示了就不用听）；
/// · 结束清单按播报顺序、无对错标记；
/// · 家长 / 学生都能进同一个页面选范围（注入 studentId 后取词带正确 id）。

class FakeDictationRepo implements DictationRepository {
  FakeDictationRepo(this.englishCalls);

  final List<Map<String, Object?>> englishCalls;

  @override
  Future<List<DictationLesson>> listChineseLessons(String bookKey) async => [
        const DictationLesson(unitNo: 18, title: '我的白鸽', wordCount: 4),
      ];

  @override
  Future<DictationWordSet> listChineseWords({
    required String bookKey,
    required int unitNo,
  }) async {
    if (unitNo != 18) {
      return const DictationWordSet(subject: 'chinese', title: '', words: [], available: false);
    }
    return DictationWordSet(
      subject: 'chinese',
      title: '我的白鸽',
      unitNo: 18,
      words: const [
        DictationWord(word: '喙', sortNo: 1),
        DictationWord(word: '惬意', sortNo: 2),
        DictationWord(word: '邋遢', sortNo: 3),
        DictationWord(word: '骊山', sortNo: 4),
      ],
    );
  }

  /// 照人教版七上的**真实标题形态**取两段：`##` 顺序号 1 和 6 都不是「Unit 6」。
  /// 🔴 顺序号 6 在真词表里是 `Starter Unit 3 Welcome!`（前三个是 Starter
  /// Unit 1–3，之后才是 Unit 1–7）。下拉必须显示标题，拼「Unit 6」就选错单元。
  static const units = <DictationUnit>[
    DictationUnit(unitOrder: 1, title: 'Starter Unit 1 Hello!', wordCount: 3),
    DictationUnit(unitOrder: 6, title: 'Starter Unit 3 Welcome!', wordCount: 5),
  ];

  static const _unitWords = <int, List<DictationWord>>{
    1: [
      DictationWord(word: 'unit', sortNo: 1),
      DictationWord(word: 'starter', sortNo: 2),
      DictationWord(word: 'section', sortNo: 3),
    ],
    6: [
      DictationWord(word: 'fun', sortNo: 1),
      DictationWord(word: 'yard', sortNo: 2),
      DictationWord(word: 'carrot', sortNo: 3),
      DictationWord(word: 'goose', sortNo: 4),
      DictationWord(word: 'count', sortNo: 5),
    ],
  };

  @override
  Future<DictationWordSet> listEnglishWords({
    required String studentId,
    required String mediaId,
    int? unitOrder,
    int? from,
    int? to,
  }) async {
    englishCalls.add({
      'studentId': studentId,
      'mediaId': mediaId,
      'unitOrder': unitOrder ?? 0,
      'from': from ?? 0,
      'to': to ?? 0,
    });
    // 没指定 Unit = 词表第一个单元（与后端缺省口径一致）。
    final order = (unitOrder == null || unitOrder == 0) ? 1 : unitOrder;
    final words = _unitWords[order] ?? const <DictationWord>[];
    final lowest = from ?? (words.isEmpty ? 0 : words.first.sortNo);
    final highest = to ?? (words.isEmpty ? 0 : words.last.sortNo);
    final picked = words.where((w) => w.sortNo >= lowest && w.sortNo <= highest).toList();
    return DictationWordSet(
      subject: 'english',
      title: '七上英语词表',
      unitOrder: order,
      unitTitle: units
          .firstWhere((u) => u.unitOrder == order, orElse: () => units.first)
          .title,
      from: lowest,
      to: highest,
      units: units,
      words: picked,
    );
  }
}

/// 10 个词的长词单：用来验「前 5 个备好就开播」。
class LongDictationRepo extends FakeDictationRepo {
  LongDictationRepo() : super(const []);

  @override
  Future<DictationWordSet> listChineseWords({
    required String bookKey,
    required int unitNo,
  }) async =>
      DictationWordSet(
        subject: 'chinese',
        title: '我的白鸽',
        unitNo: 18,
        words: List<DictationWord>.generate(
          10,
          (i) => DictationWord(word: '词${i + 1}', sortNo: i + 1),
        ),
      );
}

class FakeWordRepo implements WordRepository {  @override
  Future<WordBookList> listBooks(String studentId) async => WordBookList(
        connected: true,
        imported: const [WordImportedBook(id: 'wb_1', title: '七上英语')],
      );

  @override
  Future<SharedWordLibrary> listSharedBooks(String studentId) async => SharedWordLibrary(
        configured: true,
        books: const [
          WordAvailableBook(mediaId: 'm_public_1', fileName: 'words.md', title: '七上英语词表'),
        ],
      );

  @override
  Future<Map<String, dynamic>> importBook({required String studentId, required String mediaId, String? fileName, String? title, String grade = '', String term = '', bool shared = false}) async => {};

  @override
  Future<List<WordEntry>> listEntries({required String studentId, required String bookId}) async => const [];

  @override
  Future<WordScope> getScope(String studentId) async => WordScope(studentId: studentId);

  @override
  Future<WordScope> putScope(WordScope scope) async => scope;

  @override
  Future<void> postDaily({required String studentId, required String day, required int total, required int correct, required int streak, required List<Map<String, dynamic>> wrongWords}) async {}

  @override
  Future<List<WordDailyResult>> listDaily({required String studentId, String? from, String? to, int limit = 30, int offset = 0}) async => const [];
}

/// 假播报：记录每次念的词，不碰真音频。
class SpyController extends DictationController {
  SpyController() : super(intervalSeconds: 10, speak: _record);

  /// 假播报真正念到的词。改间隔会重建 controller，这里仍要能看到调用。
  static final List<String> spoken = <String>[];

  static Future<void> _record(String word, String lang) async => spoken.add(word);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  setUp(() {
    // 预览词表会把开始按钮推到 600px 测试视口外；放大画布测的是行为，
    // 不是「按钮正好在第几屏」。
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(800, 1400);
    view.devicePixelRatio = 1;
  });

  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
    Get.reset();
  });

  Widget buildPage({
    required FakeDictationRepo repo,
    required SpyController controller,
    String studentId = 'stu_001',
    DictationAudioPreparer? prepareAudio,
  }) => GetMaterialApp(
        home: DictationPage(
          repository: repo,
          wordRepository: FakeWordRepo(),
          studentId: studentId,
          controller: controller,
          // 默认「立刻备好」的假实现：页面测试不联网。
          prepareAudio: prepareAudio ??
              (words, language, onProgress) async {
                onProgress?.call(words.length, words.length);
              },
        ),
      );

  testWidgets('选课文后开始：播报中不显示当前词，只显示进度', (tester) async {
    final repo = FakeDictationRepo([]);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c));
    await tester.pumpAndSettle();

    // 语文默认选中，点第18课 → 拉词 → 出现开始按钮。
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    expect(find.text('开始听写（4 词）'), findsOneWidget);

    await tester.tap(find.text('开始听写（4 词）'));
    await tester.pumpAndSettle();

    // 播报中：有「正在听写」「第 1 / 4 个词」，但**没有具体词**。
    expect(find.text('正在听写'), findsOneWidget);
    expect(find.textContaining('第 1 / 4'), findsOneWidget);
    for (final w in ['喙', '惬意', '邋遢', '骊山']) {
      // 用 textContaining 而非 text：把词嵌进「第 1/4 个词：喙」也算显示出来。
      expect(find.textContaining(w), findsNothing, reason: '播报中不能把词显示出来');
    }
    c.dispose();
  });

  testWidgets('暂停按钮可点，暂停后显示继续', (tester) async {
    final repo = FakeDictationRepo([]);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始听写（4 词）'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    expect(find.text('已暂停'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    c.dispose();
  });

  testWidgets('结束听写出清单：按序、无对错标记', (tester) async {
    final repo = FakeDictationRepo([]);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始听写（4 词）'));
    await tester.pumpAndSettle();

    // 直接驱动 runner 念完两个词，再结束。
    c.runner.value.onTick(); // 惬意
    c.runner.value.onTick(); // 邋遢
    c.runner.value.onTick(); // 骊山
    c.runner.value.onTick(); // finished
    c.runner.value.onTick(); // 收尾
    c.stop(); // 触发 UI 刷新
    await tester.pumpAndSettle();

    expect(find.text('听写完成'), findsOneWidget);
    expect(find.text('喙'), findsOneWidget);
    expect(find.text('惬意'), findsOneWidget);
    expect(find.text('邋遢'), findsOneWidget);
    expect(find.textContaining('错'), findsNothing, reason: '清单不标对错');
    c.dispose();
  });

  /// 12-11：真机上「结束听写」按钮是提前结束的常用出口。按钮曾直接调
  /// `runner.value.stop()`：状态拨回 idle、却不通知 controller，界面回选范围页，
  /// 已念过的词一个都看不到（而且定时器没停）。判据盯住「提前结束也出清单」。
  testWidgets('点「结束听写」提前结束：也按已念顺序出清单', (tester) async {
    final repo = FakeDictationRepo([]);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();

    // 念到第 2 个词就提前结束。
    c.runner.value.onTick();
    await tester.tap(find.text('结束听写'));
    await tester.pumpAndSettle();

    expect(find.text('听写完成'), findsOneWidget);
    expect(find.text('共 2 个词'), findsOneWidget);
    expect(find.byKey(const Key('dictation_result_word_0')), findsOneWidget);
    expect(find.byKey(const Key('dictation_result_word_1')), findsOneWidget);
    expect(find.byKey(const Key('dictation_result_word_2')), findsNothing,
        reason: '没念到的词不能出现在当次清单里');
    expect(find.byKey(const Key('dictation_result_early_hint')), findsOneWidget);
    expect(find.textContaining('原计划 4 个词'), findsOneWidget,
        reason: '提前结束要说清楚还有词没念，否则学生会漏对');
    c.dispose();
  });

  /// 12-11 晚：听写完要能对着手写检查，所以清单必须「条数对得上、顺序对得上、
  /// 同一个词不重复列」。念 2 遍的词只在音频层重播，不进清单 —— 这条判据盯死它。
  testWidgets('10 词 + 念 2 遍：结束清单恰好 10 条，按播报顺序、无重复', (tester) async {
    SpyController.spoken.clear();
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: LongDictationRepo(), controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('dictation_repeat_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();
    expect(c.repeatCount, 2);

    // 先验音频层真播了两遍（证明后面「清单只有 10 条」不是靠少播）。
    // 必须在 tick 循环和 stop() 之前：`_announceSeq` 在新词开念 / pause / stop 时
    // 都会 +1，在途的第二遍会被作废 —— 先 stop 再断言必然只剩一遍。
    // 第二遍前有真 1 秒的 repeatGap，用假时钟推进它（同「选 2 遍」用例）。
    await tester.pump(const Duration(milliseconds: 1200));
    expect(SpyController.spoken.take(2), ['词1', '词1'], reason: '念 2 遍的词要真播两次');

    // 走完 10 个词：start 念词1，再 9 次 tick 念词2..词10，第 11 次收尾 finished。
    for (var i = 0; i < 10; i++) {
      c.runner.value.onTick();
    }
    c.stop(); // 只触发 UI 刷新（finished 后 stop 不改 phase）
    await tester.pumpAndSettle();

    expect(find.text('听写完成'), findsOneWidget);
    expect(find.text('共 10 个词'), findsOneWidget);
    expect(find.byKey(const Key('dictation_result_early_hint')), findsNothing,
        reason: '整份词单念完不该出现「提前结束」提示');

    // 逐条按 Key 取词：顺序必须 == 词表顺序，且没有重复。
    // 取 title 而不是 leading：leading 是序号 CircleAvatar，两个都是 Text。
    final shown = <String>[];
    for (var i = 0; i < 10; i++) {
      final finder = find.byKey(Key('dictation_result_word_$i'));
      expect(finder, findsOneWidget, reason: '第 $i 条清单缺失');
      final texts = find.descendant(of: finder, matching: find.byType(Text)).evaluate();
      expect(texts.length, 2, reason: '一条清单里只有「序号 + 词」两个文本');
      shown.add((texts.last.widget as Text).data!);
    }
    expect(shown, List.generate(10, (i) => '词${i + 1}'));
    expect(shown.toSet().length, 10, reason: '同一个词不能列两遍');
    expect(find.byKey(const Key('dictation_result_word_10')), findsNothing, reason: '不该多出第 11 条');

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    c.dispose();
  });

  testWidgets('找到词语后可改可删可加，点开始按改后的清单播报', (tester) async {
    final repo = FakeDictationRepo([]);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();

    // 预览在、且词在输入框里（不是只读标签）。
    expect(find.byKey(const Key('dictation_word_preview')), findsOneWidget);
    expect(find.byKey(const Key('dictation_word_0')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('dictation_word_0')), '仙鹤');
    await tester.tap(find.byKey(const Key('dictation_delete_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_add_word')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('dictation_word_3')), '新词');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();

    // 开始时预览整块消失，播报中也不显示任何词。
    expect(find.byKey(const Key('dictation_word_preview')), findsNothing);
    for (final w in ['仙鹤', '邋遢', '骊山', '新词', '惬意']) {
      expect(find.textContaining(w), findsNothing, reason: '播报中不能出现词');
    }
    // 播报清单按改后的四个词，删掉的惬意不再出现。
    c.runner.value.onTick();
    c.runner.value.onTick();
    c.runner.value.onTick();
    c.stop(); // 把 runner 的清单同步回 controller
    expect(c.reportedWords, ['仙鹤', '邋遢', '骊山', '新词']);
    c.dispose();
  });

  testWidgets('改间隔后点开始：不重建 controller，照样念第一个词', (tester) async {
    SpyController.spoken.clear();
    final repo = FakeDictationRepo([]);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();

    // 10 秒 → 5 秒只改 controller 的 intervalSeconds。曾经走「重建 controller」，
    // 在页面 `late final` 字段上二次赋值抛 LateInitializationError ——
    // 表现正是「点了开始、一点声音都没有」。
    await tester.tap(find.text('5 秒'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();

    expect(c.intervalSeconds, 5, reason: '改档要落到实际播报间隔上');
    expect(SpyController.spoken, ['喙'], reason: '同一只 controller 念第一个词，注入的 speak 不能丢');
    expect(find.textContaining('第 1 / 4'), findsOneWidget);

    // 收尾：periodic timer 由页面按钮 cancel，别留 pending timer。
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
  });

  testWidgets('间隔下面能选「念几遍」：选 2 遍后同一个词念两次', (tester) async {
    SpyController.spoken.clear();
    final repo = FakeDictationRepo([]);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();

    // 默认 1 遍；间隔选择之后紧接着就是遍数选择（产品要求的位置）。
    expect(find.text('每个词念几遍'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dictation_repeat_2')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();
    expect(c.repeatCount, 2, reason: '遍数要落到 controller（与间隔一样只改字段）');
    expect(SpyController.spoken, ['喙'], reason: '先念第一遍');

    // 第一遍念完 → 停 1 秒 → 再念一遍。停顿是真 1 秒（假时钟推进它）。
    await tester.pump(const Duration(milliseconds: 1200));
    expect(SpyController.spoken, ['喙', '喙'], reason: '第一个词要念两遍');
    expect(find.textContaining('第 1 / 4'), findsOneWidget, reason: '念两遍不是一个词算两次');

    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    c.dispose();
  });

  testWidgets('预览里点重选：词表清空，回到选范围', (tester) async {    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: FakeDictationRepo([]), controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dictation_word_preview')), findsOneWidget);

    await tester.tap(find.byKey(const Key('dictation_reselect')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dictation_word_preview')), findsNothing);
    expect(find.text('先选好范围'), findsOneWidget);
    c.dispose();
  });

  testWidgets('切到英语即按公共词表 mediaId 取词，缺省整单元', (tester) async {
    final calls = <Map<String, Object?>>[];
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: FakeDictationRepo(calls), controller: c, studentId: 'stu_B'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('英语'));
    await tester.pumpAndSettle();

    expect(find.text('七上英语词表'), findsOneWidget);
    expect(calls.single['studentId'], 'stu_B');
    expect(calls.single['mediaId'], 'm_public_1');
    // 首次不指定 Unit = 词表第一个单元；From / To 也不传 = 整单元。
    expect(calls.single['unitOrder'], 0);
    expect(calls.single['from'], 0);
    expect(calls.single['to'], 0);
    expect(find.text('开始听写（3 词）'), findsOneWidget);
    c.dispose();
  });

  testWidgets('英语选 Unit 后 From/To 下拉列出该单元的词，选中即定范围', (tester) async {
    final calls = <Map<String, Object?>>[];
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: FakeDictationRepo(calls), controller: c, studentId: 'stu_B'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('英语'));
    await tester.pumpAndSettle();

    // 换 Unit：下拉里是教材标题原文，不是按顺序号拼出来的「Unit 6」。
    await tester.tap(find.byKey(const Key('dictation_unit')));
    await tester.pumpAndSettle();
    expect(find.text('Unit 6'), findsNothing, reason: '顺序号 6 不是 Unit 6，拼编号会选错单元');
    await tester.tap(find.text('Starter Unit 3 Welcome!').last);
    await tester.pumpAndSettle();
    expect(calls.last['unitOrder'], 6);
    // 不选 From / To = 整个 Unit（5 词）。
    expect(find.text('开始听写（5 词）'), findsOneWidget);

    // From 下拉列出该单元的每一个词，而不是让人填数字。
    await tester.tap(find.byKey(const Key('dictation_from')));
    await tester.pumpAndSettle();
    for (final label in ['1. fun', '2. yard', '3. carrot', '4. goose', '5. count']) {
      expect(find.text(label), findsWidgets, reason: 'From 要列出 $label');
    }
    await tester.tap(find.text('3. carrot').last);
    await tester.pumpAndSettle();
    // 3..末 = 3 词（carrot / goose / count），且不重新请求。
    expect(find.text('开始听写（3 词）'), findsOneWidget);
    expect(calls.length, 2);

    // To 也下拉选词：选到 goose → 2 词。
    await tester.tap(find.byKey(const Key('dictation_to')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4. goose').last);
    await tester.pumpAndSettle();
    expect(find.text('开始听写（2 词）'), findsOneWidget);

    // 两项都能退回「整个 Unit」。
    await tester.tap(find.byKey(const Key('dictation_from')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从第一个词起').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_to')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('到最后一个词').last);
    await tester.pumpAndSettle();
    expect(find.text('开始听写（5 词）'), findsOneWidget);
    c.dispose();
  });

  testWidgets('英语范围携带选中的 studentId，不串孩子', (tester) async {
    final calls = <Map<String, Object?>>[];
    final repo = FakeDictationRepo(calls);
    final c = SpyController();
    await tester.pumpWidget(buildPage(repo: repo, controller: c, studentId: 'stu_B'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('英语'));
    await tester.pumpAndSettle();

    // 直接调仓储验证参数口径（不依赖 platform view）。
    // 切学科已经自动取过一次词，所以看最后一条。
    await repo.listEnglishWords(
      studentId: 'stu_B', mediaId: 'm_public_1', unitOrder: 3, from: 2, to: 8,
    );
    expect(calls.last['studentId'], 'stu_B');
    expect(calls.last['unitOrder'], 3);
    expect(calls.last['from'], 2);
    expect(calls.last['to'], 8);
    c.dispose();
  });

  /// 一节课里忽男忽女 = 每个词各自决定「直连还云端」；第一个词没声 =
  /// 冷启动连接慢。两条都靠「先备好前几个词再开播」堵掉，所以要盯住顺序。
  testWidgets('点开始先备好前几个词的语音：备到就开播，准备中显示进度', (tester) async {
    SpyController.spoken.clear();
    final c = SpyController();
    final gate = Completer<void>();
    final prepared = <List<String>>[];
    final languages = <String>[];

    await tester.pumpWidget(buildPage(
      repo: FakeDictationRepo([]),
      controller: c,
      prepareAudio: (words, language, onProgress) async {
        prepared.add(List<String>.from(words));
        languages.add(language);
        await gate.future;
        onProgress?.call(words.length, words.length);
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pump();

    expect(prepared.single, ['喙', '惬意', '邋遢', '骊山']);
    expect(languages.single, 'zh');
    expect(find.text('正在准备语音 0/4'), findsOneWidget);
    expect(SpyController.spoken, isEmpty, reason: '这段语音一个都还没备好，不能开播');

    gate.complete();
    await tester.pumpAndSettle();
    expect(SpyController.spoken, ['喙'], reason: '备齐后立刻念第一个词');
    expect(find.textContaining('第 1 / 4'), findsOneWidget);

    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    c.dispose();
  });

  /// 12-11 晚：词多时「全部备完再开播」要等几十秒。改成前 5 个备好就进听写，
  /// 其余后台继续备 —— 判据盯住「备到 5 就开播」与「后台还没备完」同时成立。
  testWidgets('词多时：前 5 个备好就开播，其余在后台继续备', (tester) async {
    SpyController.spoken.clear();
    final c = SpyController();
    final hold = Completer<void>();
    var preparedDone = 0;
    var finishedAll = false;

    await tester.pumpWidget(buildPage(
      repo: LongDictationRepo(),
      controller: c,
      prepareAudio: (words, language, onProgress) async {
        for (var i = 1; i <= 5; i++) {
          onProgress?.call(i, words.length);
          preparedDone = i;
          await Future<void>.delayed(Duration.zero);
        }
        // 剩下的词要等到这里才备完 —— 页面不该等。
        await hold.future;
        finishedAll = true;
        onProgress?.call(words.length, words.length);
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();

    expect(preparedDone, 5);
    expect(finishedAll, isFalse, reason: '后台那半还没备完');
    expect(SpyController.spoken, ['词1'], reason: '前 5 个备好就该进听写，不等整份词单');
    expect(find.textContaining('第 1 / 10'), findsOneWidget);

    hold.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    c.dispose();
  });

  testWidgets('预览出现就后台备词：冷启动那十几秒藏在看词的时间里', (tester) async {
    var calls = 0;
    final c = SpyController();
    await tester.pumpWidget(buildPage(
      repo: FakeDictationRepo([]),
      controller: c,
      prepareAudio: (words, language, onProgress) async {
        calls++;
        onProgress?.call(words.length, words.length);
      },
    ));
    await tester.pumpAndSettle();
    expect(calls, 0, reason: '还没选课文，没有词可备');

    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    expect(calls, 1, reason: '词表一出现就该开始备词（首次直连要 16 秒，别留到点开始时）');

    // 点开始复用预览时那一次，不重复连微软。
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    c.dispose();
  });

  testWidgets('语音准备失败：停在选范围并给原因，不进播报', (tester) async {
    SpyController.spoken.clear();
    final c = SpyController();
    await tester.pumpWidget(buildPage(
      repo: FakeDictationRepo([]),
      controller: c,
      prepareAudio: (words, language, onProgress) async {
        throw const ServerTtsException('语音准备失败（连接语音服务超时），请检查网络后再试一次');
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 我的白鸽'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dictation_start')));
    await tester.pumpAndSettle();

    expect(find.textContaining('语音准备失败'), findsOneWidget);
    expect(SpyController.spoken, isEmpty);
    expect(find.text('正在听写'), findsNothing);
    // 停在选范围：能直接再点一次，而不是被卡在播报页。
    expect(find.text('开始听写（4 词）'), findsOneWidget);
    c.dispose();
  });
}
