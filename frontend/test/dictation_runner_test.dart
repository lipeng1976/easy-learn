import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:easy_learn_app/controllers/dictation_controller.dart';
import 'package:easy_learn_app/controllers/dictation_runner.dart';

void main() {
  group('DictationRunner 播报调度', () {
    test('start 立即念第 0 个词，间隔 tick 依次念，不跳词', () {
      final r = DictationRunner(intervalSeconds: 10);
      expect(r.start(['喙', '惬意', '邋遢']), '喙');
      expect(r.onTick(), '惬意');
      expect(r.onTick(), '邋遢');
      expect(r.reportedWords, ['喙', '惬意', '邋遢']);
    });

    test('念完最后一个词后再等一个间隔才 finished（留书写时间）', () {
      final r = DictationRunner();
      r.start(['apple', 'book']);
      expect(r.onTick(), 'book');
      expect(r.isFinished, false, reason: '刚念完最后一个词不能立刻结束');
      expect(r.nextTickSpeaks, false);
      expect(r.onTick(), null);
      expect(r.isFinished, true);
    });

    test('暂停冻结进度：暂停期间 tick 不念词、清单不变', () {
      final r = DictationRunner();
      r.start(['一', '二', '三']);
      expect(r.onTick(), '二');
      r.pause();
      expect(r.onTick(), null);
      expect(r.onTick(), null);
      expect(r.reportedWords, ['一', '二'], reason: '暂停期间不能偷跑');
      expect(r.cursor, 1);
    });

    test('恢复接着念下一个词，不重念当前词也不跳词', () {
      final r = DictationRunner();
      r.start(['一', '二', '三', '四']);
      r.onTick(); // 二
      r.pause();
      r.resume();
      expect(r.onTick(), '三', reason: '恢复后应是下一个，不是重念二、也不是跳到四');
      expect(r.reportedWords, ['一', '二', '三']);
    });

    test('清单按播报顺序、只有词，没有对错字段', () {
      final r = DictationRunner();
      r.start(['甲', '乙']);
      r.onTick();
      expect(r.reportedWords, ['甲', '乙']);
      // 清单里是原样的词，没有「✓甲」「乙(错)」这类标记 —— 判分是学生自己的事。
      expect(r.reportedWords.any((w) => w.contains('✓') || w.contains('错')), isFalse);
    });

    test('空词表不进 playing，清单为空', () {
      final r = DictationRunner();
      expect(r.start([]), null);
      expect(r.isFinished, true);
      expect(r.reportedWords, isEmpty);
    });

    test('stop 保留已念清单但状态回 idle', () {
      final r = DictationRunner();
      r.start(['A', 'B']);
      r.onTick();
      r.stop();
      expect(r.isPlaying, false);
      expect(r.reportedWords, ['A', 'B']);
    });
  });

  group('DictationController 注入接缝', () {
    test('注入 speak 后 start/pause 通过假函数完成，不碰真音频', () async {
      final spoken = <String>[];
      final c = DictationController(
        intervalSeconds: 10,
        speak: (word, lang) async {
          spoken.add('$lang:$word');
        },
      );
      await c.start(['喙', '惬意'], 'zh');
      expect(spoken, ['zh:喙']);
      c.pause();
      expect(c.isPaused, true);
      c.dispose();
    });

    /// 「念两遍」的听感是「读完 → 停 1 秒 → 再读一遍」。
    /// 判据只看调用次数与顺序：同一个词连续两次，且清单里仍只算一个词。
    test('播放次数=2：同一个词念两遍，清单不重复计词', () async {
      final spoken = <String>[];
      final c = DictationController(
        intervalSeconds: 10,
        repeatCount: 2,
        repeatGap: Duration.zero, // 测试不等真 1 秒
        speak: (word, lang) async => spoken.add(word),
      );

      await c.start(['喙', '惬意'], 'zh');

      expect(spoken, ['喙', '喙'], reason: '第一个词要念完停一下再念一遍');
      expect(c.reportedWords, ['喙'], reason: '念两遍仍是清单里的一个词');
      expect(c.runner.value.total, 2, reason: '遍数不能把总词数撑成 4');
      c.dispose();
    });

    test('默认只念一遍（不选就是 1 遍）', () async {
      final spoken = <String>[];
      final c = DictationController(
        intervalSeconds: 10,
        speak: (word, lang) async => spoken.add(word),
      );

      await c.start(['喙'], 'zh');

      expect(spoken, ['喙']);
      c.dispose();
    });

    /// 暂停后不能再补念第二遍：定时器停了、但重复读的协程还挂在 1 秒停顿上，
    /// 孩子会在「已暂停」的界面上再听到一声。
    test('暂停会作废还没念的第二遍', () async {      final spoken = <String>[];
      final gate = Completer<void>();
      final c = DictationController(
        intervalSeconds: 10,
        repeatCount: 2,
        repeatGap: Duration.zero,
        speak: (word, lang) async {
          spoken.add(word);
          if (spoken.length == 1) await gate.future;
        },
      );

      final opening = c.start(['喙'], 'zh');
      // 让 start 走进第一遍的 speak，再暂停（第一遍还没念完）。
      await Future<void>.delayed(Duration.zero);
      c.pause();
      gate.complete();
      await opening;
      await Future<void>.delayed(Duration.zero);

      expect(spoken, ['喙'], reason: '暂停之后不能再冒出第二遍');
      c.dispose();
    });

    /// 产品口径的后半句：「整个时间间隔还是不同词语第一遍间隔的时长」。
    /// 若把定时器挪到「第一个词念完两遍」之后再起表，第二个词就会被推迟到
    /// 第一遍 + 停顿 + 第二遍之后 —— 间隔越念越长，判据必须能看见。
    test('念两遍不吃掉不同词之间的间隔（仍按第一遍的秒数起表）', () async {
      final spoken = <String>[];
      final c = DictationController(
        intervalSeconds: 2,
        repeatCount: 2,
        speak: (word, lang) async => spoken.add(word),
      );

      unawaited(c.start(['一', '二'], 'zh'));
      await Future<void>.delayed(const Duration(milliseconds: 2600));

      expect(spoken, ['一', '一', '二'],
          reason: '第二个词应在第 2 秒开始，而不是等第一遍两读都念完');
      c.dispose();
    });
  });
}
