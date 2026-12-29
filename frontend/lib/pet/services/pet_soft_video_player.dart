import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'pet_skill_video_loader.dart';

/// 用 libmpv + FFmpeg 软解播放萌宠必杀技视频。
///
/// 为什么需要它：真机上 `video_player`（ExoPlayer / 系统 MediaCodec）出现
/// 「冷启动第一招靠重试能播、播完后第二招起连播全失败」且播放层拿不到
/// 原生错误堆栈。libmpv 自带 FFmpeg 解码，配置 `hwdec: 'no'` 强制纯软解，
/// 整条解码链不经过系统 MediaCodec，同一批 mp4 字节照常可播。
///
/// [open] 返回的实例把 `Player` 的若干事件流汇总成 [ValueNotifier]，
/// 让播放层能沿用「进度 / 暂停 / 完成 / 出错」同一套交互与兜底逻辑。
/// 打开与释放都带超时，避免任何平台调用永久挂起。
class PetSoftVideoPlayer extends ChangeNotifier {
  PetSoftVideoPlayer._(this._player, this.videoController) {
    _subs.add(_player.stream.playing.listen((v) {
      isPlaying = v;
      notifyListeners();
    }));
    _subs.add(_player.stream.completed.listen((v) {
      if (v) isCompleted = true;
      notifyListeners();
    }));
    _subs.add(_player.stream.position.listen((v) {
      position = v;
      notifyListeners();
    }));
    _subs.add(_player.stream.duration.listen((v) {
      duration = v;
      notifyListeners();
    }));
    _subs.add(_player.stream.error.listen((v) {
      hasError = true;
      errorDescription = v;
      notifyListeners();
    }));
  }

  final Player _player;
  final VideoController videoController;
  final List<StreamSubscription<dynamic>> _subs = [];

  bool isPlaying = false;
  bool isCompleted = false;
  bool hasError = false;
  String? errorDescription;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  /// 打开 [target]。超时或 libmpv 起不来时释放资源并返回 null，由调用方
  /// 上报诊断并降级占位；绝不把异常抛到 UI 层。
  static Future<PetSoftVideoPlayer?> open(
    PetVideoTarget target, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      MediaKit.ensureInitialized();
    } catch (_) {
      return null;
    }
    final player = Player();
    // 强制纯软解：Android 默认 `hwdec: auto-safe` 仍会碰系统 MediaCodec，
    // 正是这台真机卡死的那一层。`vo` 保持默认 gpu，仅渲染走 OpenGL。
    final controller = VideoController(
      player,
      configuration: const VideoControllerConfiguration(
        hwdec: 'no',
        enableHardwareAcceleration: true,
      ),
    );
    try {
      final media = target.path != null
          ? Media(target.path!)
          : Media(target.uri!.toString(), httpHeaders: target.headers);
      await player.open(media, play: false).timeout(timeout);
      return PetSoftVideoPlayer._(player, controller);
    } catch (_) {
      await player.dispose().catchError((_) {});
      return null;
    }
  }

  Future<void> play() => _player.play();
  Future<void> pause() => _player.pause();

  Future<void> release() async {
    for (final s in _subs) {
      await s.cancel().catchError((_) {});
    }
    _subs.clear();
    await _player.dispose().catchError((_) {});
  }

  @override
  void dispose() {
    unawaited(release());
    super.dispose();
  }
}
