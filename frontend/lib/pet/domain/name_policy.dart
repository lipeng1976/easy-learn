/// §8.2 / §9.2 儿童命名统一校验：2~8 字 + 敏感词过滤。
///
/// 接入点：生产环境请在此处替换为伴学系统现有敏感词表（家长/学生双端词库），
/// 只需实现 [NamePolicy.wordSource] 返回词表即可；UI 与控制器零改动。
class NamePolicy {
  const NamePolicy({List<String>? blockedWords})
      : blockedWords = blockedWords ?? _minimalBlockedWords;

  /// 最小内置词表（仅作本地评审兜底，非完整词库）
  static const List<String> _minimalBlockedWords = [
    '傻', '笨蛋', '蠢', '死', '滚', '妈的', '操', '白痴', '废物', '去死',
    '色', '裸', '赌', '毒品', '自杀', '打架', '恐怖',
  ];

  /// 真机 / 正式环境接入点：把此处指向伴学系统既有敏感词表
  static List<String>? wordSource;

  final List<String> blockedWords;

  List<String> get _effectiveWords => wordSource ?? blockedWords;

  /// 按 Unicode 字符数（非 UTF-16 code unit）计长度
  static int charLength(String s) => s.runes.length;

  /// 返回错误文案；null 表示通过
  String? validate(String raw) {
    final name = raw.trim();
    final len = charLength(name);
    if (len < 2 || len > 8) return '名字要 2~8 个字哦';
    final normalized = _normalize(name);
    for (final word in _effectiveWords) {
      if (word.isEmpty) continue;
      if (normalized.contains(_normalize(word))) return '这个名字不太合适，换一个试试吧～';
    }
    return null;
  }

  /// 去空白与常见标点/变体符号，抵抗简单插空绕过
  static String _normalize(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\.,!?，。！？、\-_~*~·]'), '');
}