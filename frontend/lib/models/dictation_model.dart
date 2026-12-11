/// 听写词源与范围。
///
/// 两条词源刻意分成两个结果类：语文是公共课后词表（选第几课），
/// 英语是公共词表库里当前年级词表的区间（Unit + From/To）。硬塞进一个类会让
/// 「Unit 几」和「第几课」混成一个字段，界面上就会出现「Unit 18」这种鬼话。
library;

/// 语文可选的一课。
class DictationLesson {
  const DictationLesson({
    required this.unitNo,
    required this.title,
    required this.wordCount,
  });

  final int unitNo;
  final String title;
  final int wordCount;

  String get label => '第 $unitNo 课 $title';

  factory DictationLesson.fromJson(Map<String, dynamic> json) => DictationLesson(
        unitNo: int.tryParse('${json['unitNo'] ?? ''}') ?? 0,
        title: (json['title'] ?? '').toString(),
        wordCount: int.tryParse('${json['wordCount'] ?? ''}') ?? 0,
      );
}

/// 一个词（播报条目）。`pinyin` 可空：听写阶段只报词，不对答案。
class DictationWord {
  const DictationWord({
    required this.word,
    required this.sortNo,
    this.pinyin = '',
  });

  final String word;
  final int sortNo;
  final String pinyin;

  factory DictationWord.fromJson(Map<String, dynamic> json) => DictationWord(
        word: (json['word'] ?? '').toString(),
        sortNo: int.tryParse('${json['sortNo'] ?? ''}') ?? 0,
        pinyin: (json['pinyin'] ?? '').toString(),
      );
}

/// 英语词表里的一个单元。用来填「Unit 几」下拉，免得让用户填数字。
class DictationUnit {
  const DictationUnit({
    required this.unitOrder,
    required this.title,
    required this.wordCount,
  });

  final int unitOrder;
  final String title;
  final int wordCount;

  /// 下拉显示的原标题（`Unit 6 A Day in the Life` / `Starter Unit 3 Welcome!`）。
  /// 🔴 禁止按顺序号拼 `Unit N`：七上词表有 Starter Unit 1–3 + Unit 1–7 共
  /// 10 个 `##` 标题，顺序号 6 实际是 Starter Unit 3 —— 拼成「Unit 6」会让
  /// 家长选「6」却听到第三单元的词（2026-12-11 真机踩过）。
  String get displayTitle => title.isEmpty ? 'Unit $unitOrder' : title;

  String get label => displayTitle;

  factory DictationUnit.fromJson(Map<String, dynamic> json) => DictationUnit(
        unitOrder: int.tryParse('${json['unitOrder'] ?? ''}') ?? 0,
        title: (json['unit'] ?? '').toString(),
        wordCount: int.tryParse('${json['wordCount'] ?? ''}') ?? 0,
      );
}

/// 取词结果。语文 / 英语都收敛成这个形状，播报页不关心词从哪来。
class DictationWordSet {
  const DictationWordSet({
    required this.subject,
    required this.title,
    required this.words,
    this.available = true,
    this.unitNo = 0,
    this.unitOrder = 0,
    this.unitTitle = '',
    this.from = 0,
    this.to = 0,
    this.units = const <DictationUnit>[],
  });

  /// `chinese` / `english`。
  final String subject;
  final String title;
  final List<DictationWord> words;
  final bool available;
  final int unitNo;
  final int unitOrder;
  final String unitTitle;

  /// 英语：闭区间两端的单元内序号；0 = 没选（= 从第一个 / 到最后一个）。
  final int from;
  final int to;

  /// 英语词表的单元目录，用于「Unit 几」下拉。
  final List<DictationUnit> units;

  /// 播报顺序 = 取词顺序。**清单也按这个顺序**，不排序、不标对错。
  List<String> get orderedWords => words.map((w) => w.word).toList();

  String get rangeLabel => subject == 'chinese'
      ? '第 $unitNo 课 $title · ${words.length} 词'
      : '${unitTitle.isEmpty ? 'Unit $unitOrder' : unitTitle} · ${words.length} 词';

  /// 英语：按 From / To（单元内序号，闭区间）切片；两端为空则取整单元。
  /// 词表本身就是 Unit 全量，所以切范围不需要再请求。
  List<DictationWord> slice({int? from, int? to}) {
    if (words.isEmpty) return const <DictationWord>[];
    final lowest = from ?? words.first.sortNo;
    final highest = to ?? words.last.sortNo;
    return words.where((w) => w.sortNo >= lowest && w.sortNo <= highest).toList();
  }

  factory DictationWordSet.fromChineseJson(Map<String, dynamic> json) =>
      DictationWordSet(
        subject: 'chinese',
        title: (json['title'] ?? '').toString(),
        available: json['available'] != false,
        unitNo: int.tryParse('${json['unitNo'] ?? ''}') ?? 0,
        words: _words(json['words']),
      );

  factory DictationWordSet.fromEnglishJson(Map<String, dynamic> json) =>
      DictationWordSet(
        subject: 'english',
        title: (json['title'] ?? '').toString(),
        available: json['available'] != false,
        unitOrder: int.tryParse('${json['unitOrder'] ?? ''}') ?? 0,
        unitTitle: (json['unit'] ?? '').toString(),
        from: int.tryParse('${json['from'] ?? ''}') ?? 0,
        to: int.tryParse('${json['to'] ?? ''}') ?? 0,
        units: (json['units'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => DictationUnit.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
        words: _words(json['words']),
      );

  static List<DictationWord> _words(dynamic raw) => (raw is List)
      ? raw
          .whereType<Map>()
          .map((m) => DictationWord.fromJson(Map<String, dynamic>.from(m)))
          .toList()
      : const <DictationWord>[];
}
