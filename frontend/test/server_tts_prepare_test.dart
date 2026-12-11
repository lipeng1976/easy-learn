import 'dart:io';
import 'dart:typed_data';

import 'package:easy_learn_app/services/edge_tts_client.dart';
import 'package:easy_learn_app/services/server_tts.dart';
import 'package:easy_learn_app/services/tts_audio_cache.dart';
import 'package:easy_learn_app/services/tts_voice.dart';
import 'package:flutter_test/flutter_test.dart';

/// 听写「先备齐再开播」的判据。必须能证伪到下面三件事：
/// · 每个词都真的落成 `000.mp3` + `meta.json`（否则播报时又去联网，
///   直连一失败就换 Qwen 女声，孩子听到忽男忽女）；
/// · 同一份词单第二次备不碰网络（缓存命中，秒开）；
/// · 直连失败就抛出来，**绝不退回云端女声** —— 一致 > 可用。
class _FakeEdge extends EdgeTtsClient {
  _FakeEdge({this.fail = false});

  bool fail;
  int calls = 0;
  final List<String> texts = <String>[];
  final List<String> voices = <String>[];

  @override
  Future<Uint8List> synthesize({
    required String text,
    String language = 'en',
    String? voice,
    Duration? timeout,
  }) async {
    calls++;
    texts.add(text);
    voices.add(voice ?? '');
    if (fail) throw const EdgeTtsException('连不上朗读接口', code: 'network');
    return Uint8List.fromList(List<int>.filled(2048, 1));
  }
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tts_prepare_');
    ServerTts.audioCache = TtsAudioCache(rootDir: () async => root);
    ServerTts.resetDirectCooldown();
  });

  tearDown(() async {
    ServerTts.audioCache = TtsAudioCache();
    ServerTts.resetDirectCooldown();
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  });

  test('备齐：每个词都落成本地 mp3 + meta，进度如实回调', () async {
    final edge = _FakeEdge();
    ServerTts.edgeClient = edge;
    final progress = <String>[];

    await ServerTts.prepareWords(
      ['喙', '惬意', '喙'], // 重复词只备一次
      onProgress: (done, total) => progress.add('$done/$total'),
    );

    expect(edge.calls, 2, reason: '去重后两个词各合成一次');
    // 并行合成，完成顺序不保证 —— 判据只看「都备了、音色对」。
    expect(edge.texts.toSet(), {'喙', '惬意'});
    expect(edge.voices.toSet(), {TtsVoices.localMaleZh},
        reason: '直连必须钉住本机男声，不能落成云端女声');

    for (final word in ['喙', '惬意']) {
      final files = await ServerTts.audioCache.lookup(
        ServerTts.digestOf(word, 'zh'),
      );
      expect(files, isNotNull, reason: '「$word」没落盘，播报时就会再联网换音色');
      expect(files!.single.path.endsWith('.mp3'), isTrue);
    }
    expect(progress.length, 2);
    expect(progress.last, '2/2');
  });

  /// 12-11 晚：词多时逐个合成要几十秒，改成并行。并发量必须有上限 ——
  /// 一次开十几条微软长连接只会被限流，反而更慢。
  test('并行备词：同时最多 3 路，全部落盘', () async {
    final edge = _SlowEdge();
    ServerTts.edgeClient = edge;

    await ServerTts.prepareWords(
      List<String>.generate(9, (i) => '词$i'),
    );

    expect(edge.calls, 9);
    expect(edge.peak, 3, reason: '并发上限 3：再多容易被语音服务限流');
    expect(edge.peak, greaterThan(1), reason: '必须真的并行，否则词多时还是逐个等');
  });

  test('第二次备同一份词单：全命中缓存，不碰网络', () async {
    final edge = _FakeEdge();
    ServerTts.edgeClient = edge;
    await ServerTts.prepareWords(['喙', '惬意']);
    expect(edge.calls, 2);

    final again = <String>[];
    await ServerTts.prepareWords(['喙', '惬意'], onProgress: (d, t) => again.add('$d/$t'));

    expect(edge.calls, 2, reason: '缓存命中就完全不该再连微软 —— 这才是「第二次才有声」的正解');
    expect(again, ['1/2', '2/2']);
  });

  test('英语用英文男声，与中文词不共用同一份缓存', () async {
    final edge = _FakeEdge();
    ServerTts.edgeClient = edge;
    await ServerTts.prepareWords(['goose'], language: 'en');
    expect(edge.voices.single, TtsVoices.localMaleEn);
    expect(
      ServerTts.digestOf('goose', 'en'),
      isNot(ServerTts.digestOf('goose', 'zh')),
      reason: '英文词不能命中中文音色的文件',
    );
  });

  test('直连失败：抛出可读原因，一个字都不落盘（不退回女声）', () async {
    final edge = _FakeEdge(fail: true);
    ServerTts.edgeClient = edge;

    await expectLater(
      ServerTts.prepareWords(['喙']),
      throwsA(isA<ServerTtsException>()
          .having((e) => e.code, 'code', 'prepare_failed')
          .having((e) => e.message, 'message', contains('语音准备失败'))),
    );
    // 网络类失败重试一次，然后放弃 —— 不换音色继续念。
    expect(edge.calls, 2);
    expect(await ServerTts.audioCache.lookup(ServerTts.digestOf('喙', 'zh')), isNull);
  });

  /// 播到还没备好的词时，必须由这里补备（并复用后台的在途合成），
  /// 不能直接交给 `speak` —— 那会走网关 Qwen 女声的降级链。
  test('ensureWordPrepared：缺就补一遍、有了就不再联网、在途只连一次', () async {
    final edge = _FakeEdge();
    ServerTts.edgeClient = edge;

    await ServerTts.ensureWordPrepared('喙', 'zh');
    expect(edge.calls, 1);

    await ServerTts.ensureWordPrepared('喙', 'zh');
    expect(edge.calls, 1, reason: '缓存命中不能再连微软');

    // 两路同时要同一个词：只合成一次。
    await Future.wait([
      ServerTts.ensureWordPrepared('惬意', 'zh'),
      ServerTts.ensureWordPrepared('惬意', 'zh'),
    ]);
    expect(edge.calls, 2, reason: '在途合成要按 digest 去重');
  });

  test('403：不重试（不会自己好），直接给原因', () async {
    var calls = 0;
    ServerTts.edgeClient = _ForbiddenEdge(() => calls++);

    await expectLater(
      ServerTts.prepareWords(['喙']),
      throwsA(isA<ServerTtsException>().having((e) => e.code, 'code', 'prepare_failed')),
    );
    expect(calls, 1, reason: '403 是算法/UA 被拒，重试只是白等');
  });
}

/// 慢一点的假直连：用来量「同时在飞几条连接」，只在全部落盘后才返回。
class _SlowEdge extends EdgeTtsClient {
  int calls = 0;
  int live = 0;
  int peak = 0;

  @override
  Future<Uint8List> synthesize({
    required String text,
    String language = 'en',
    String? voice,
    Duration? timeout,
  }) async {
    calls++;
    live++;
    if (live > peak) peak = live;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    live--;
    return Uint8List.fromList(List<int>.filled(2048, 1));
  }
}

class _ForbiddenEdge extends EdgeTtsClient {  _ForbiddenEdge(this.onCall);

  final void Function() onCall;

  @override
  Future<Uint8List> synthesize({
    required String text,
    String language = 'en',
    String? voice,
    Duration? timeout,
  }) async {
    onCall();
    throw const EdgeTtsException('朗读接口拒绝连接 HTTP 403', code: 'forbidden');
  }
}
