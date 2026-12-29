import 'dart:convert';
import 'package:flutter/services.dart';

/// §9.5 台词库加载器：直接读设计期落地的 JSON 资产
/// （design/art/pet-dialogue-library.json 的拷贝），文案与逻辑分离。
class DialogueLine {
  final String id;
  final String text;
  final String trigger;
  final String? memo;

  const DialogueLine({
    required this.id,
    required this.text,
    required this.trigger,
    this.memo,
  });
}

/// §9.5 选句规则：trigger 匹配 + 亲密度分档 + 24h 不重复 + 连续 2 次同句降权。
class DialogueRepository {
  DialogueRepository({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final Map<String, List<DialogueLine>> _pools = {};
  final Map<String, DateTime> _usedAt = {};
  final DateTime Function() _clock;

  String? _lastId;
  int _lastCount = 0;
  int _seq = 0;

  bool get isLoaded => _pools.isNotEmpty;

  Future<void> load() async {
    try {
      final raw = await rootBundle.loadString('assets/data/pet-dialogue-library.json');
      final root = json.decode(raw) as Map<String, dynamic>;
      final pools = root['pools'] as Map<String, dynamic>;
      _pools.clear();
      pools.forEach((key, value) {
        final lines = (value as Map<String, dynamic>)['lines'] as List<dynamic>;
        _pools[key] = lines
            .map((e) => DialogueLine(
                  id: e['id'] as String,
                  text: e['text'] as String,
                  trigger: e['trigger'] as String? ?? '',
                  memo: e['memo'] as String?,
                ))
            .toList();
      });
    } catch (_) {
      // §9.1 反向隔离：台词资产缺失不阻塞业务侧启动
      _pools.clear();
    }
  }

  /// 清空选句历史（单测 / 跨日重置用）
  void resetHistory() {
    _usedAt.clear();
    _lastId = null;
    _lastCount = 0;
    _seq = 0;
  }

  /// 按池 + 触发语义选句。
  ///
  /// - [trigger]：语义键（pat / feed / miss / idle / checkin_result / checkin_win /
  ///   checkin_feynman / checkin_fix / streak / broke / wrong / revive / picky / mood / adopt / skill）
  /// - [intimacy]：用于亲密度分档（低 <30 / 中 30~70 / 高 >70）
  /// - [fallbackId]：显式指定 fallback 时，若该句 24h 未用则直接命中，保证可达
  String pick(
    String pool,
    Map<String, String> memo, {
    String? trigger,
    String? fallbackId,
    int intimacy = 0,
  }) {
    final lines = _pools[pool] ?? [];
    if (lines.isEmpty) return '……';

    final now = _clock();
    bool usedWithin24h(String id) {
      final at = _usedAt[id];
      return at != null && now.difference(at).inHours < 24;
    }

    // 1) trigger 匹配 + 亲密度分档
    final matched = trigger == null
        ? lines
        : lines.where((l) => _triggerMatches(l.trigger, trigger, intimacy)).toList();
    final source = matched.isNotEmpty ? matched : lines;

    // 2) 24h 去重 + 连续 2 次同句降权
    var candidates = source
        .where((l) => !usedWithin24h(l.id) && !(l.id == _lastId && _lastCount >= 2))
        .toList();
    if (candidates.isEmpty) {
      candidates = source.where((l) => !(l.id == _lastId && _lastCount >= 2)).toList();
    }
    if (candidates.isEmpty) candidates = source;

    // 3) 数据优先（JSON selection 规则 2）：有记忆槽数据且模板齐全时，
    //    绝不让 fallbackId 短路把「又是{item}？」「今天复习了{minutes}分钟」饿死。
    final withData = candidates
        .where((l) => _hasPlaceholders(l.text) && _hasAllPlaceholders(l.text, memo))
        .toList();

    // 4) 无数据台词可用时，fallbackId 显式指定且 24h 未用则直达（保证 _fb 分支可达）
    if (withData.isEmpty && fallbackId != null) {
      final fb = source.firstWhere(
        (l) => l.id == fallbackId,
        orElse: () => lines.firstWhere((l) => l.id == fallbackId,
            orElse: () => const DialogueLine(id: '', text: '', trigger: '')),
      );
      if (fb.id.isNotEmpty && !usedWithin24h(fb.id)) {
        _record(fb.id, now);
        return _render(fb.text, memo);
      }
    }

    DialogueLine chosen;
    if (withData.isNotEmpty) {
      chosen = withData[_seq % withData.length];
    } else {
      chosen = candidates.firstWhere(
        (l) => l.id.endsWith('_fb'),
        orElse: () => candidates[_seq % candidates.length],
      );
    }
    _record(chosen.id, now);
    return _render(chosen.text, memo);
  }

  void _record(String id, DateTime now) {
    _usedAt[id] = now;
    if (_lastId == id) {
      _lastCount += 1;
    } else {
      _lastId = id;
      _lastCount = 1;
    }
    _seq += 1;
  }

  /// JSON 中 trigger 为中文描述，这里按关键词映射到语义键。
  bool _triggerMatches(String desc, String trigger, int intimacy) {
    const keywords = <String, List<String>>{
      'adopt': ['领养'],
      'pat': ['抚摸'],
      'feed': ['喂'],
      'picky': ['挑剔', '同款'],
      'miss': ['惦记'],
      'idle': ['主页', '余额'],
      'checkin_start': ['顶部细条'],
      'checkin_result': ['结算页'],
      'checkin_win': ['全对结算', '欢呼'],
      'checkin_feynman': ['费曼复述'],
      'checkin_fix': ['学生纠正'],
      'streak': ['streak='],
      'broke': ['断签'],
      'wrong': ['答错', '错题本'],
      'revive': ['复活'],
      'mood': ['档'],
      'skill': ['必杀技', '学会'],
    };
    final words = keywords[trigger];
    if (words == null) return false;
    if (!words.any(desc.contains)) return false;

    // 亲密度分档（低<30 / 中30-70 / 高>70）
    final tier = intimacy < 30 ? '低' : (intimacy <= 70 ? '中' : '高');
    final hasTier = desc.contains('亲密度低') || desc.contains('亲密度中') || desc.contains('亲密度高');
    if (hasTier && trigger == 'pat') return desc.contains('亲密度$tier');
    if (hasTier && trigger == 'miss') return desc.contains('亲密度$tier');
    return true;
  }

  /// 按 id 精确取句（认主仪式等关键台词，保证每次一致）
  String byId(String id, Map<String, String> memo) {
    for (final lines in _pools.values) {
      for (final l in lines) {
        if (l.id == id) return _render(l.text, memo);
      }
    }
    return '……';
  }

  bool hasId(String id) {
    for (final lines in _pools.values) {
      for (final l in lines) {
        if (l.id == id) return true;
      }
    }
    return false;
  }

  bool _hasPlaceholders(String text) => text.contains(RegExp(r'\{\w+\}'));

  bool _hasAllPlaceholders(String text, Map<String, String> memo) {
    final regex = RegExp(r'\{(\w+)\}');
    for (final m in regex.allMatches(text)) {
      final key = m.group(1);
      if (key == null || !memo.containsKey(key) || memo[key]!.isEmpty) return false;
    }
    return true;
  }

  String _render(String text, Map<String, String> memo) {
    var out = text;
    memo.forEach((k, v) => out = out.replaceAll('{$k}', v));
    return out;
  }
}