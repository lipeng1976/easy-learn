import 'package:record/record.dart';

/// 朗读录音用到的**那几个**硬件动作。
///
/// ## 为什么中间要隔一层
///
/// 不是为了"解耦"好看，是为了**失败路径可测**。`AudioRecorder` 一构造就打平台
/// 通道，单元测试里只能拿到 MissingPluginException，于是「权限被拒 / start 抛错 /
/// stop 抛错」这三条最容易写错的路径一条都测不了 —— 它们恰恰都发生在真机上，
/// 而真机上看到的现象是"按钮点了没反应"，最难回头定位。
///
/// 隔一层之后，测试可以递一个只会按剧本失败/成功的假录音器进来。
abstract class ReadAloudRecorder {
  /// 有没有录音权限；`true` 时会顺带发起系统授权框（record 的默认行为）。
  Future<bool> hasPermission();

  Future<void> start(String path);

  /// 停止并返回真正写盘的路径；没拿到文件时是 `null`。
  Future<String?> stop();

  /// 丢掉这次录音（不落盘）。
  Future<void> cancel();

  Future<void> dispose();
}

/// 真机实现：包一层 `record`。
class RecordReadAloudRecorder implements ReadAloudRecorder {
  /// 懒创建：`AudioRecorder()` 构造时就打平台通道。只在真的要录音时才 new，
  /// 这样渲染计划页上的入口卡、跑 flutter test 都不会碰录音硬件。
  AudioRecorder? _inner;
  AudioRecorder get _rec => _inner ??= AudioRecorder();

  @override
  Future<bool> hasPermission() => _rec.hasPermission();

  @override
  Future<void> start(String path) => _rec.start(
        // 语音档：单声道 48kbps。默认码率下一段 10 分钟的朗读接近 10MB，
        // 而本机 dev-server 的请求体上限是 12MB —— 越长的朗读越可能
        // 「录完了传不上去」。语音清晰度对朗读打卡足够。
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 48000,
          numChannels: 1,
        ),
        path: path,
      );

  @override
  Future<String?> stop() => _rec.stop();

  @override
  Future<void> cancel() => _rec.cancel();

  @override
  Future<void> dispose() async => _inner?.dispose();
}
