import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../constants/attachment_limits.dart';
import '../models/read_aloud_model.dart';
import 'attachment_player.dart';

/// 朗读记录列表。学生端与家长端共用同一份 widget。
///
/// ## 回放靠回调，不靠本地路径
///
/// 第一版这里直接 `player.setFilePath(log.audioPath)` —— 于是家长端一行
/// 播放键都没有（音频只在孩子手机上）。现在字节已经在服务端，播放要按
/// 「谁在看」决定走本地还是走网络，那个判断属于 controller（它手里有 db 与身份），
/// 所以这里只收一个 [loadAudio] 回调。
///
/// 回调给 null 就整个不显示播放键：**不要显示一个点了没反应的按钮** ——
/// 那与「录音坏了」无法区分。
class ReadAloudLogsView extends StatelessWidget {
  const ReadAloudLogsView({
    super.key,
    required this.logs,
    this.loadAudio,
    this.title = '打卡记录',
    this.emptyHint = '还没有朗读打卡记录',
  });

  final List<ReadAloudLog> logs;

  /// 取某条记录的录音字节；null = 这个页面不支持回放。
  final Future<Uint8List?> Function(ReadAloudLog log)? loadAudio;

  final String title;
  final String emptyHint;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text('共 ${logs.length} 条', style: const TextStyle(color: Colors.grey)),
          ],
        ),
        const SizedBox(height: 8),
        if (logs.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Center(child: Text(emptyHint)),
          )
        else
          ...logs.map((log) {
            final loader = loadAudio;
            // 没有音频就不显示播放键：一条 0 秒的「点了没反应」比没有更糟。
            final canPlay = loader != null && log.hasAudio;
            return Card(
              child: ListTile(
                leading: CircleAvatar(
                  child: Text(log.subject.substring(0, 1)),
                ),
                title: Text('${log.subject} · ${log.materialTitle}'),
                subtitle: Text(
                  '${log.durationLabel} · ${_formatTime(log.submittedAt)}'
                  '${log.points > 0 ? ' · +${log.points}分' : ' · 未达计分'}',
                ),
                trailing: canPlay
                    ? IconButton(
                        icon: const Icon(Icons.play_circle_outline),
                        tooltip: '听这段录音',
                        onPressed: () => openAttachmentPlayer(
                          context: context,
                          title: '${log.subject} · ${log.materialTitle}',
                          kind: AttachmentKind.audio,
                          mimeType: kReadAloudAudioMime,
                          loadBytes: () => loader(log),
                        ),
                      )
                    : const Icon(Icons.mic_off_outlined, color: Colors.grey),
              ),
            );
          }),
      ],
    );
  }

  /// `2026-11-29T10:30:00.000` → `2026-11-29 10:30`。
  ///
  /// 不直接用 `substring(0, 16)`：本地存的是 ISO 串、服务端回的是带时区的
  /// 另一套写法，长度不一定够 16，短串上 substring 会抛 RangeError。
  static String _formatTime(String raw) {
    if (raw.isEmpty) return '';
    final text = raw.replaceFirst('T', ' ');
    return text.length <= 16 ? text : text.substring(0, 16);
  }
}
