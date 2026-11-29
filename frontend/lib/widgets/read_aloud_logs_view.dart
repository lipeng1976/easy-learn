import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../models/read_aloud_model.dart';

/// 朗读记录列表。学生端与家长端共用同一份 widget，
/// 家长端传 `player: null` → 不显示回放（音频只存在孩子手机上）。
class ReadAloudLogsView extends StatelessWidget {
  const ReadAloudLogsView({
    super.key,
    required this.logs,
    this.player,
    this.title = '打卡记录',
  });

  final List<ReadAloudLog> logs;
  final AudioPlayer? player;
  final String title;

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
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: Text('还没有朗读打卡记录')),
          )
        else
          ...logs.map((log) => Card(
                child: ListTile(
                  leading: CircleAvatar(
                    child: Text(log.subject.substring(0, 1)),
                  ),
                  title: Text('${log.subject} · ${log.materialTitle}'),
                  subtitle: Text(
                    '${log.durationLabel} · ${log.submittedAt.substring(0, 16)}'
                    '${log.points > 0 ? ' · +${log.points}分' : ' · 未达计分'}',
                  ),
                  trailing: player == null || log.audioPath.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.play_arrow),
                          onPressed: () => player!.setFilePath(log.audioPath),
                        ),
                ),
              )),
      ],
    );
  }
}
