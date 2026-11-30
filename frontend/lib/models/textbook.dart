/// 教材：ima 里的「骨架 MD」导入后落库的样子。
///
/// 一本书 → 若干节，每节一行标题 + 一串考点。**没有正文** —— 出题要的是
/// 「考什么」，正文留在 ima 的 PDF 里（见 `doc/textbook-ima-format.md`）。
class TextbookBook {
  const TextbookBook({
    required this.id,
    required this.title,
    this.subject = '',
    this.unitCount = 0,
    this.sourceMediaId = '',
    this.grade = '',
    this.term = '',
  });

  final String id;
  final String title;
  final String subject;
  final int unitCount;

  /// ima 文件 id：`available` 列表靠它判断「这本导过没有」。
  final String sourceMediaId;

  /// 书的年级 / 学期（如 `七上`）。空串 = 导入时还没标注（老数据）。
  /// 配置页用它比对「这本书是不是当前年级的」。
  final String grade;
  final String term;

  factory TextbookBook.fromJson(Map<String, dynamic> json) => TextbookBook(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        subject: (json['subject'] ?? '').toString(),
        unitCount: (json['unitCount'] as num?)?.toInt() ?? 0,
        sourceMediaId: (json['sourceMediaId'] ?? '').toString(),
        grade: (json['grade'] ?? '').toString(),
        term: (json['term'] ?? '').toString(),
      );
}

/// ima 目录里的一个候选文件（还没导入）。
class TextbookCandidate {
  const TextbookCandidate({
    required this.mediaId,
    required this.fileName,
    this.importedBookId,
    this.unitCount = 0,
  });

  final String mediaId;
  final String fileName;

  /// 非空 = 这本已经导入过（再导会覆盖章节、保留 id）。
  final String? importedBookId;
  final int unitCount;

  bool get imported => importedBookId != null && importedBookId!.isNotEmpty;
}

/// `GET /data/textbook/books` 的结果。
///
/// `connected:false` 是**正常状态**（没开通 ima）：界面把「从 ima 导入」
/// 整块藏起来，但要继续显示已导入的书 —— 已导入的教材不依赖 ima。
class TextbookLibrary {
  const TextbookLibrary({
    this.connected = false,
    this.folderPath = '',
    this.books = const <TextbookBook>[],
    this.available = const <TextbookCandidate>[],
    this.reason = '',
  });

  final bool connected;

  /// ima 里该学科教材应在的目录（「目录没有」时告诉家长建在哪）。
  final String folderPath;

  /// 已导入的书。
  final List<TextbookBook> books;

  /// ima 里可导入的 md（未导入的也在里面）。
  final List<TextbookCandidate> available;

  /// `ima_unavailable` / `folder_missing` / `ima_read_error`，空 = 一切正常。
  final String reason;

  static const empty = TextbookLibrary();

  factory TextbookLibrary.fromJson(Map<String, dynamic> json) {
    List<T> parse<T>(Object? raw, T Function(Map<String, dynamic>) one) {
      if (raw is! List) return <T>[];
      return raw
          .whereType<Map>()
          .map((item) => one(Map<String, dynamic>.from(item)))
          .toList();
    }

    return TextbookLibrary(
      connected: json['connected'] == true,
      folderPath: (json['folderPath'] ?? '').toString(),
      books: parse(json['books'], TextbookBook.fromJson),
      available: parse(
        json['available'],
        (one) => TextbookCandidate(
          mediaId: (one['mediaId'] ?? '').toString(),
          fileName: (one['fileName'] ?? '').toString(),
          importedBookId: one['importedBookId']?.toString(),
          unitCount: (one['unitCount'] as num?)?.toInt() ?? 0,
        ),
      ),
      reason: (json['reason'] ?? '').toString(),
    );
  }
}

/// 公共教材库里的一本候选书（还没导入到孩子名下）。
///
/// 与私有 [TextbookCandidate] 的区别只有一个：**年级学期是书自带的**。
/// 公共库按 `公共教材/<年级><学期>/<学科>/` 存放，目录就是属性，
/// 导入时不再让家长选年级 —— 少一个能填错的地方。
class SharedTextbookBook {
  const SharedTextbookBook({
    required this.mediaId,
    required this.fileName,
    this.grade = '',
    this.term = '',
    this.importedBookId,
    this.unitCount = 0,
  });

  final String mediaId;
  final String fileName;

  /// 来自它所在的目录名（`初一上` → `初一` + `上`）。
  final String grade;
  final String term;

  /// 非空 = 这本已经导进这个孩子名下（再导会覆盖章节、保留 id）。
  final String? importedBookId;
  final int unitCount;

  bool get imported => importedBookId != null && importedBookId!.isNotEmpty;

  factory SharedTextbookBook.fromJson(Map<String, dynamic> json) =>
      SharedTextbookBook(
        mediaId: (json['mediaId'] ?? '').toString(),
        fileName: (json['fileName'] ?? '').toString(),
        grade: (json['grade'] ?? '').toString(),
        term: (json['term'] ?? '').toString(),
        importedBookId: json['importedBookId']?.toString(),
        unitCount: (json['unitCount'] as num?)?.toInt() ?? 0,
      );
}

/// `GET /data/textbook/shared` 的结果。
///
/// **恒 2xx**：没配公共库、孩子没填年级、目录不存在 —— 都只是「现在没有
/// 可选的」，不是错误。`reason` 让界面说一句有用的话：
/// · `shared_ima_unavailable` → 服务端还没配公共库（家长无需知道细节，藏入口）
/// · `grade_missing`          → 先去填孩子年级（这个能行动）
/// · `folder_missing`         → 公共库里还没有对应年级的教材（等运维）
/// · `ima_read_error`         → 公共库一时读不到，稍后再试
class SharedTextbookLibrary {
  const SharedTextbookLibrary({
    this.configured = false,
    this.grade = '',
    this.term = '',
    this.termFiltered = false,
    this.books = const <SharedTextbookBook>[],
    this.reason = '',
    this.missing = const <String>[],
    this.rootPath = '',
  });

  /// 服务端是否配了公共库（`IMA_SHARED_*` 三件套齐全）。
  final bool configured;

  /// 服务端按孩子档案归一后的年级。
  final String grade;
  final String term;

  /// 服务端是否**真的按学期过滤了**。
  ///
  /// 档案里没填学期时为 false：这时上下册都会列出来（硬过滤会让书架变空），
  /// 界面据此分组并说明，别让家长以为「初一上里怎么有下册」。
  final bool termFiltered;

  final List<SharedTextbookBook> books;

  /// 空 = 正常有书。其余见类注释。
  final String reason;

  /// 缺了哪几个配置键（只在 `shared_ima_unavailable` 时有值，给运维看）。
  final List<String> missing;
  final String rootPath;

  static const empty = SharedTextbookLibrary();

  factory SharedTextbookLibrary.fromJson(Map<String, dynamic> json) {
    final rawBooks = json['books'];
    return SharedTextbookLibrary(
      configured: json['configured'] == true,
      grade: (json['grade'] ?? '').toString(),
      term: (json['term'] ?? '').toString(),
      termFiltered: json['termFiltered'] == true,
      reason: (json['reason'] ?? '').toString(),
      rootPath: (json['rootPath'] ?? '').toString(),
      missing: (json['missing'] is List)
          ? (json['missing'] as List).map((one) => one.toString()).toList()
          : const <String>[],
      books: rawBooks is List
          ? rawBooks
              .whereType<Map>()
              .map((one) => SharedTextbookBook.fromJson(Map<String, dynamic>.from(one)))
              .toList()
          : const <SharedTextbookBook>[],
    );
  }
}

/// 一节（章 / 单元）。
class TextbookUnit {
  const TextbookUnit({
    required this.unitNo,
    required this.title,
    this.summary = '',
    this.pageHint = '',
  });

  /// 文档顺序（1 起）—— 不是从标题里解析出的章号。
  final int unitNo;
  final String title;

  /// 「、」分隔的考点。出题时被切成知识点。
  final String summary;
  final String pageHint;

  /// 下拉里显示的一行。带页码是因为家长对着纸质书找章节时，页码比章号快。
  String get label => pageHint.isEmpty ? '$unitNo. $title' : '$unitNo. $title（p$pageHint）';

  factory TextbookUnit.fromJson(Map<String, dynamic> json) => TextbookUnit(
        unitNo: (json['unitNo'] as num?)?.toInt() ?? 0,
        title: (json['title'] ?? '').toString(),
        summary: (json['summary'] ?? '').toString(),
        pageHint: (json['pageHint'] ?? '').toString(),
      );
}
