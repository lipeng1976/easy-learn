import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

/// 技能视频的**本机副本** —— 「解锁后首次加载、之后不再联网」的地基。
///
/// ## 为什么必须有本机这一层
///
/// 视频不再打进 APK（2026-12-26 定案），所以每次播放都得从服务端取字节。
/// 不做缓存的话，同一招每播一次都要重新走一遍网络：弱网下就是
/// 「点了半天黑屏」，而它明明昨天播过。
///
/// 机制照 `lib/services/tts_audio_cache.dart`（伴读音频缓存）逐条搬过来 ——
/// 那套是被真机验证过的，不另发明：
///
///  · **先查本机，命中就一个请求都不发** —— 不是「请求失败了再退回本机」，
///    那是两回事：弱网下前者秒开，后者要等一次超时。
///  · 落盘**先写 `.part` 再改名** —— 中途被杀不会留下一个「看起来完整」的短文件。
///  · 按「最近使用」淘汰（LRU），命中时刷新时间戳。
///  · **任何一步失败只留 debug 日志，不抛** —— 缓存是加速层，
///    它坏了应当退回「每次都联网」，而不是让播放整个失败。
///
/// ## 为什么用应用支持目录而不是临时目录
///
/// 与伴读缓存同一条理由（见 `tts_audio_cache.dart` 的 `_root`）：
/// 临时目录系统随时会清，「昨天存的今天没了」这种失败没人能解释。
/// 技能视频恰恰是**跨天反复播**的东西，最经不起被清。
///
/// ## 与 `video_source_io.dart` 的分工
///
/// 那个文件把字节写进**临时目录**再播（作业附件的退路），不落长期缓存。
/// 这里写进支持目录、带 LRU —— 两者刻意不共用：附件是一次性的，
/// 技能视频是要反复播的。
class PetSkillVideoCache {
  PetSkillVideoCache({
    this.rootDir,
    this.limitBytes = defaultMaxBytes,
    this.keepBytes = defaultKeepBytes,
  });

  /// 测试接缝：换掉根目录。
  ///
  /// ⚠️ 生产走 [getApplicationSupportDirectory]，而
  /// `test/helpers/db_test_helper.dart` 的 `_TempDirPathProvider`
  /// **只覆盖 documents 与 temporary** —— 不注入 `rootDir` 的缓存测试
  /// 会落到真实支持目录，污染下一台机器。
  final Future<Directory> Function()? rootDir;

  /// 上限 24MB，超了删到 18MB。
  ///
  /// 为什么按字节而不是按「段数」：技能视频长度不一（实测 2.6~5.0MB），
  /// 段数估不准占用。24MB 够放 9 段里的 5~8 段 —— 一个孩子的宠物
  /// 同时解锁的带视频技能远到不了这个数，超限时删的一定是早就不播的。
  static const int defaultMaxBytes = 24 * 1024 * 1024;
  static const int defaultKeepBytes = 18 * 1024 * 1024;

  final int limitBytes;
  final int keepBytes;

  Future<Directory> _root() async {
    final make = rootDir;
    if (make != null) return make();
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/pet_skills');
  }

  /// 某一招的本机文件名。
  ///
  /// 用素材的 ASCII 名而不是 skillId：那样在目录里一眼能看出是哪一段。
  /// 2026-12-27 已恢复为「积分复原前调测通过版本」的命名（无版本前缀）——
  /// 服务端 9 段与 12:30 入库的字节逐字节一致，设备上当时的无前缀缓存
  /// 可直接命中；v2_/v3_/v4_ 试验期缓存不会命中，由 LRU 自然淘汰。
  String fileNameFor(int skillId, String fileName) =>
      '$skillId-$fileName';

  Future<File> _file(int skillId, String fileName) async =>
      File('${(await _root()).path}/${fileNameFor(skillId, fileName)}');

  /// 视频对应的 meta 文件。
  ///
  /// ⚠️ 必须取 `.path` 再拼：`File.toString()` 给的是 `File: '…'` 这种
  /// 调试串，直接插进去会得到一个必然写不出来的路径
  /// （Windows 上是 `PathNotFoundException`，错误信息里还带着 `File: '…'`
  /// —— 2026-12-27 就是这条让 `save` 每次都走进 catch、缓存根本没生效）。
  Future<File> _meta(int skillId, String fileName) async =>
      File('${(await _file(skillId, fileName)).path}.meta.json');

  /// 本机有没有这一招的可用副本。有就返回文件（顺手刷新「最近使用」），
  /// 没有返回 null。
  ///
  /// **小于 1024 字节当缺失**：几百字节的 mp4 播出来是杂音，
  /// 比「没有」更难排查 —— 与 `tts_audio_cache.dart` 的 `lookup` 同一条口径。
  Future<File?> find(int skillId, String fileName) async {
    try {
      final file = await _file(skillId, fileName);
      if (!await file.exists()) return null;
      if (await file.length() < 1024) {
        // 残片不算存过：直接删掉，否则每次都会白查一遍。
        await file.delete();
        return null;
      }
      unawaited(_touch(skillId, fileName));
      return file;
    } catch (cause) {
      debugPrint('技能视频本机副本读不出来（当没有处理）：$cause');
      return null;
    }
  }

  /// 把字节存成这一招的副本。返回存好的文件；存不进去返回 null。
  ///
  /// **不抛**：磁盘满、目录没权限、被系统清过 —— 任何一种都只该让这次
  /// 播放退回「联网取」，不该让播放失败。
  Future<File?> save(
    int skillId,
    String fileName,
    List<int> bytes, {
    void Function(Object cause)? onFailure,
  }) async {
    if (bytes.length < 1024) {
      debugPrint('技能视频只有 ${bytes.length} 字节，不存本机（下次仍需联网）');
      return null;
    }
    try {
      final file = await _file(skillId, fileName);
      final dir = file.parent;
      if (!await dir.exists()) await dir.create(recursive: true);

      // 先写 .part 再改名：中途被杀不会留下「看起来完整」的短文件。
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(file.path);

      await _writeMeta(skillId, fileName, bytes.length);
      await trim();
      return file;
    } catch (cause) {
      debugPrint('技能视频写不进本机（下次仍需联网）：$cause');
      // 真机没有 logcat，把异常原文交给 loader 上报服务端（诊断用）。
      onFailure?.call(cause);
      // 半套文件不能留：`find` 虽然会判缺失，但它会白占空间。
      try {
        final file = await _file(skillId, fileName);
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return null;
    }
  }

  Future<void> _writeMeta(int skillId, String fileName, int bytes) async {
    await (await _meta(skillId, fileName)).writeAsString(
      jsonEncode({'skillId': skillId, 'bytes': bytes, 'at': DateTime.now().toIso8601String()}),
      flush: true,
    );
  }

  /// 刷新「最近使用」时间戳。失败不算错 —— 它只影响淘汰顺序。
  Future<void> _touch(int skillId, String fileName) async {
    try {
      await _writeMeta(skillId, fileName, await (await _file(skillId, fileName)).length());
    } catch (_) {}
  }

  /// 超过 [limitBytes] 就按「最久未用」删到 [keepBytes]。
  ///
  /// 与伴读缓存的差别：这里**没有子目录**，一技能一个文件 + 一个 meta，
  /// 所以直接扫根目录，不用先按 digest 分组。
  Future<void> trim() async {
    try {
      final root = await _root();
      if (!await root.exists()) return;

      final metas = <File>[];
      var total = 0;
      await for (final node in root.list(followLinks: false)) {
        if (node is! File) continue;
        // `.part` 是写一半的残片，不算占用（它马上会被改名或删掉）。
        if (node.path.endsWith('.part')) continue;
        final bytes = await node.length();
        total += bytes;
        if (node.path.endsWith('.meta.json')) metas.add(node);
      }

      if (total <= limitBytes) return;

      // ⚠️ 淘汰额度必须按**视频文件真实字节**算，不能用 meta 的大小（~80B）：
      // 否则 live 几乎减不动，循环会把整库视频一路删光 —— 缓存刚写完就被清空，
      // 结果每播一招都重新联网（2026-12-27 真机日志实证）。
      final entries = <_CacheEntry>[];
      for (final meta in metas) {
        final stem = meta.path.substring(
          0,
          meta.path.length - '.meta.json'.length,
        );
        final video = File(stem);
        final videoBytes = await video.exists() ? await video.length() : 0;
        var at = 0;
        try {
          final decoded = jsonDecode(await meta.readAsString());
          at = DateTime.tryParse('${decoded['at']}')?.millisecondsSinceEpoch ?? 0;
        } catch (_) {}
        // meta 读不出来（被清过、写坏了）就退到文件自己的修改时间：
        // 宁可淘汰顺序不准，也不要让这一项永远排在最后、永远删不掉。
        if (at == 0) at = (await meta.stat()).modified.millisecondsSinceEpoch;
        entries.add(_CacheEntry(meta, videoBytes + await meta.length(), at));
      }
      entries.sort((a, b) => a.at.compareTo(b.at));
      var live = total;
      for (final entry in entries) {
        if (live <= keepBytes) break;
        await _deleteEntry(entry);
        live -= entry.bytes;
      }
    } catch (cause) {
      debugPrint('技能视频缓存清理失败（忽略）：$cause');
    }
  }

  /// 删一项（它的视频文件与 meta 一起删）。
  Future<void> _deleteEntry(_CacheEntry entry) async {
    try {
      final dir = entry.file.parent;
      final stem = entry.file.path;
      final stemNoMeta = stem.endsWith('.meta.json')
          ? stem.substring(0, stem.length - '.meta.json'.length)
          : stem;
      await for (final sibling in dir.list(followLinks: false)) {
        if (sibling is! File) continue;
        if (!sibling.path.startsWith(stemNoMeta)) continue;
        await sibling.delete();
      }
    } catch (_) {}
  }

  /// 给诊断用：缓存了几段、占多少字节。
  Future<({int count, int bytes})> info() async {
    try {
      final root = await _root();
      if (!await root.exists()) return (count: 0, bytes: 0);
      var count = 0;
      var bytes = 0;
      await for (final node in root.list(followLinks: false)) {
        if (node is! File) continue;
        if (node.path.endsWith('.meta.json')) {
          count++;
          continue;
        }
        bytes += await node.length();
      }
      return (count: count, bytes: bytes);
    } catch (_) {
      return (count: 0, bytes: 0);
    }
  }
}

class _CacheEntry {
  const _CacheEntry(this.file, this.bytes, this.at);

  final File file;
  final int bytes;
  final int at;
}
