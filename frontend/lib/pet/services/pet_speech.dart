import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../services/edge_tts_client.dart';
import '../../services/tts_audio_cache.dart';
import '../data/pet_catalog_store.dart';
import '../data/pet_defs.dart';

/// 萌宠台词配音：按宠物 id 绑定的音色（见 [PetDef.voice]）把气泡里的话
/// 念出来（猫玲薇＝俏皮少女音 / 猫小九＝少年音）。
///
/// ## 为什么用直连 Edge TTS 而不是系统 TTS 或伴读的 ServerTts
///
/// · 学生那台鸿蒙 + 卓易通没有安卓 `TextToSpeechService`，系统 TTS 在那台
///   机器上不可用（见 `server_tts.dart` 类注释）；
/// · 伴读的 [ServerTts] 音色固定（本机男声 / 云端 Qwen 女声），且把「男声 =
///   本机、女声 = 云端」写进了缓存键约定 —— 不能为了宠物另塞一套音色；
/// · 这里直接复用 [EdgeTtsClient]（伴读已在手机直连验证过的那条路），只换
///   每只宠物自己的 `voice`，单独走 `TtsAudioCache`（键带音色与文本，
///   不与伴读的男声缓存串槽）。
///
/// ## 失败静默
///
/// 声音是气泡的加分项：合成/播放/缓存任何一步失败只留 debug 日志，
/// 不抛错、不弹提示、不影响打卡结果展示 —— 「没有声音」也不能变成报错。
class PetSpeech {
  PetSpeech._();

  static const EdgeTtsClient _edge = EdgeTtsClient();
  static final TtsAudioCache _cache = TtsAudioCache();
  static AudioPlayer? _player;

  /// 播放代次：stop / 新一句会 ++，旧合成回来发现代次变了就不播。
  static int _generation = 0;

  /// 测试接缝：替换真正的合成+播放（widget 测试不能连网也不能起播放器）。
  @visibleForTesting
  static Future<void> Function(String text, String voice)? speakForTest;

  /// 测试接缝：替换真正的停止。
  @visibleForTesting
  static Future<void> Function()? stopForTest;

  /// 某只宠物的配音音色（唯一来源是图鉴 [PetDef.voice]）。
  static String voiceForPet(String petId) =>
      petDefById(petId)?.voice ?? PetCatalogStore.I.pets.first.voice;

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// 用这只宠物的音色念 [text]。返回时只保证已发起合成/播放，不保证已出声。
  static Future<void> speak(String text, {required String petId}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final voice = voiceForPet(petId);
    final hook = speakForTest;
    if (hook != null) {
      await hook(trimmed, voice);
      return;
    }
    if (!isSupported) return;

    await stop();
    final gen = ++_generation;
    try {
      final file = await _audioFile(trimmed, voice);
      if (file == null || gen != _generation) return;
      final player = _player ??= AudioPlayer();
      try {
        await player.stop();
      } catch (_) {}
      await player.setAudioSource(AudioSource.file(file.path));
      if (gen != _generation) return;
      unawaited(player.play().catchError((Object e) {
        debugPrint('萌宠语音播放失败（静默跳过）：$e');
      }));
    } catch (e) {
      debugPrint('萌宠语音不可用（静默跳过）：$e');
    }
  }

  /// 停掉正在念的台词（关闭浮层 / 离开页面时调用）。
  static Future<void> stop() async {
    final hook = stopForTest;
    if (hook != null) {
      await hook();
      return;
    }
    _generation++;
    try {
      await _player?.stop();
    } catch (_) {}
  }

  /// 取（或合成后落盘）这句台词的音频文件。缓存键 = 音色 + 文本。
  static Future<File?> _audioFile(String text, String voice) async {
    final digest =
        sha256.convert(utf8.encode('pet-voice-v1\n$voice\n$text')).toString();
    final hit = await _cache.lookup(digest);
    if (hit != null && hit.isNotEmpty) return hit.first;

    final bytes = await _edge.synthesize(
      text: text,
      language: 'zh',
      voice: voice,
      timeout: const Duration(seconds: 20),
    );
    final file = await _cache.putChunk(digest, 0, bytes, ext: 'mp3');
    if (file != null) await _cache.commit(digest, 1, ext: 'mp3');
    return file;
  }
}
