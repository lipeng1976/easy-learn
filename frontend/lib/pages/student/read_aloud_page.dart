import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/read_aloud_controller.dart';
import '../../pet/widgets/pet_checkin_overlay.dart';
import '../../widgets/read_aloud_logs_view.dart';
import '../../design/tokens.dart';

/// 朗读打卡页：选素材（或自读）→ 录音 → 停止即打卡。
///
/// 录音字节上传到服务端存储，家长端因此能听；本机那份留着做离线回放
/// （见 `ReadAloudController.loadAudioBytes`：先本地、后服务端）。
class ReadAloudPage extends StatefulWidget {
  const ReadAloudPage({super.key});

  @override
  State<ReadAloudPage> createState() => _ReadAloudPageState();
}

class _ReadAloudPageState extends State<ReadAloudPage> {
  late final ReadAloudController c;

  @override
  void initState() {
    super.initState();
    c = Get.isRegistered<ReadAloudController>()
        ? Get.find<ReadAloudController>()
        : Get.put(ReadAloudController());
    c.load();
  }

  @override
  Widget build(BuildContext context) {
    // 整个套在 Obx 里：`canPop` 必须跟着 recording 变。只把 body 包进 Obx 的话，
    // 开始录音后 canPop 还是上一次 build 算出来的 true，返回键照样能走。
    return Obx(() => PopScope(
          canPop: !c.recording.value,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            _confirmLeave();
          },
          child: Scaffold(
            appBar: AppBar(title: const Text('朗读打卡')),
            body: Obx(() => ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _subjectSwitch(),
                    const SizedBox(height: 16),
                    _materialSection(),
                    const SizedBox(height: 24),
                    _recorderPanel(),
                    // 朗读打卡完成 → 和做题打卡一样，萌宠从屏幕右边缘爬出，
                    // 用鼓励的话夸一句（朗读不看对错，语气恒为 praise）。
                    if (c.lastSavedLogId.value.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      PetCheckInEmerge(
                        quizId: c.lastSavedLogId.value,
                        earnedPoints: c.lastSavedPoints.value,
                        waitForCheckin: true,
                      ),
                    ],
                    if (c.error.value.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(c.error.value,
                          style: const TextStyle(color: Colors.red)),
                    ],
                    if (c.notice.value.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(c.notice.value,
                          style: const TextStyle(
                              fontSize: AppType.labelSize, color: Colors.orange)),
                    ],
                    if (c.audioUploadFailed.value) ...[
                      const SizedBox(height: 12),
                      const Text(
                        '这次录音没传上云端，打卡已记上，但家长端听不到。检查网络后可另录一条。',
                        style: TextStyle(fontSize: AppType.labelSize, color: Colors.orange),
                      ),
                    ],
                    const SizedBox(height: 28),
                    ReadAloudLogsView(
                      logs: c.logs,
                      loadAudio: c.loadAudioBytes,
                      onDelete: c.deleteLog,
                    ),
                  ],
                )),
          ),
        ));
  }

  /// 录音中想离开：说清楚会丢什么，再让他自己决定。
  ///
  /// 不默默"停掉并保存" —— 那是替孩子决定这段算打卡；
  /// 也不默默继续录 —— 麦克风会在后台一直亮着，计时也一直涨。
  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('正在录音'),
        content: const Text('现在离开会丢掉这次朗读：不记打卡、不给积分。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('继续朗读'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('放弃并离开'),
          ),
        ],
      ),
    );
    if (leave != true) return;
    await c.cancel();
    if (!mounted) return;
    Get.back();
  }

  Widget _subjectSwitch() => Row(
        children: [
          for (final s in const ['英语', '语文'])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(s),
                selected: c.subject.value == s,
                onSelected: c.recording.value ? null : (_) => c.switchSubject(s),
              ),
            ),
        ],
      );

  Widget _materialSection() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('朗读素材', style: TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          // 自读永远是第一个选项：ima 没开通时它是唯一选项，不能没有。
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.menu_book_outlined),
            title: const Text('自己拿书读'),
            subtitle: const Text('不用 app 素材，直接开始录音计时'),
            selected: c.isSelfRead,
            onTap: c.recording.value ? null : () => c.selectMaterial(null),
          ),
          if (c.materials.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('暂无 app 素材，可先自己拿书读。',
                  style: TextStyle(color: Colors.grey)),
            )
          else
            ...c.materials.map((m) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.article_outlined),
                  title: Text('${m.title} · 第${m.lessonNo}课'),
                  subtitle: Text('${m.charCount} 字'),
                  selected: c.selectedMaterial.value?.id == m.id,
                  onTap: c.recording.value ? null : () => c.selectMaterial(m),
                )),
        ],
      );

  Widget _recorderPanel() => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: c.recording.value ? Colors.red.shade50 : Colors.blue.shade50,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          children: [
            Icon(c.recording.value ? Icons.mic : Icons.mic_none,
                size: 48, color: c.recording.value ? Colors.red : Colors.blue),
            const SizedBox(height: 8),
            Obx(() => Text(
                  _fmt(c.elapsedSec.value),
                  style: const TextStyle(fontSize: AppType.displaySize, fontWeight: FontWeight.w700),
                )),
            const SizedBox(height: 4),
            const Text('满 1 分钟起计分，5 分钟 2 倍，10 分钟 4 倍',
                style: TextStyle(fontSize: AppType.labelSize, color: Colors.grey)),
            const SizedBox(height: 16),
            Obx(() => c.busy.value
                ? const CircularProgressIndicator()
                : ElevatedButton.icon(
                    onPressed: () async {
                      if (c.recording.value) {
                        await c.stop();
                      } else {
                        await c.start();
                      }
                    },
                    icon: Icon(c.recording.value ? Icons.stop : Icons.mic),
                    label: Text(c.recording.value ? '停止并打卡' : '开始朗读'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: c.recording.value ? Colors.red : null,
                      foregroundColor: c.recording.value ? Colors.white : null,
                    ),
                  )),
          ],
        ),
      );

  static String _fmt(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}
