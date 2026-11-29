import 'dart:typed_data';

/// 朗读录音的**本地文件**操作（网页版）。
///
/// 网页版没有文件系统，所以两个函数都退化：
/// · [prepareReadAloudPath] 给不出路径 ⇒ 录音页明确提示「请在 App 里录」
/// · [readAudioFileBytes] 读不到字节 ⇒ 回放自动改走服务端那条
///
/// ⚠️ 不要在这里编一个 `memory://` 之类的假路径。假路径会让录音走到
/// `start(path: 假路径)` 才失败，报出来的是一句平台通道错误 ——
/// 与「麦克风坏了」长得一样。宁可在这里就返回 null。

Future<String?> prepareReadAloudPath() async => null;

Future<Uint8List?> readAudioFileBytes(String filePath) async => null;

/// 网页版没有本地文件，没什么可删的。
Future<void> deleteAudioFile(String filePath) async {}
