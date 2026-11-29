import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// 朗读录音的**本地文件**操作（原生平台）。
///
/// 与 `video_source_io.dart` 同一个套路：网页版没有文件系统，那边是
/// `read_aloud_audio_stub.dart`，两个文件导出同名函数。
/// 分出来的理由不是「优雅」，是**编译期必须**：`dart:io` 在 Web 上不存在，
/// 直接 import 会让整个 Web 构建失败。

/// 给这次录音准备一个落盘路径。
///
/// 目录 `文档/read_aloud/` 不存在就建。返回 `null` 表示这台设备给不出路径
/// （权限、存储不可用），调用方据此明确提示，而不是拿一个空串去 start。
Future<String?> prepareReadAloudPath() async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    final readDir = Directory(path.join(dir.path, 'read_aloud'));
    if (!await readDir.exists()) await readDir.create(recursive: true);
    return path.join(
      readDir.path,
      'ra_${DateTime.now().microsecondsSinceEpoch}.m4a',
    );
  } catch (_) {
    return null;
  }
}

/// 读一个本地录音文件的字节。
///
/// **文件不在了返回 null，不抛**：学生换手机、清过缓存、或这条记录本来
/// 就是家长端拉下来的（它没有本地文件），都走这条 —— 上层接着去服务端要。
Future<Uint8List?> readAudioFileBytes(String filePath) async {
  if (filePath.isEmpty) return null;
  try {
    final file = File(filePath);
    if (!await file.exists()) return null;
    return await file.readAsBytes();
  } catch (_) {
    return null;
  }
}

/// 删掉一个本地录音文件（放弃这次录音时用）。
///
/// 删不掉不算错：留一个孤儿文件，比让"放弃并离开"这个动作报错更可接受 ——
/// 那一刻用户在往外走，不该再看到一句他没法处理的失败。
Future<void> deleteAudioFile(String filePath) async {
  if (filePath.isEmpty) return;
  try {
    final file = File(filePath);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}
