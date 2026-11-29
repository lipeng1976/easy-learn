import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/read_aloud_controller.dart';
import '../../widgets/read_aloud_logs_view.dart';

/// 朗读打卡记录页（学生 / 家长共用）。
///
/// 可见范围由服务端 RLS 决定（`app.visible_students`）：
/// 学生只看到自己，家长看到自己 active 的孩子。客户端不自己筛，
/// 否则家长解除结伴后还会看到缓存里的旧孩子记录。
class ReadAloudLogsPage extends StatefulWidget {
  const ReadAloudLogsPage({super.key});

  @override
  State<ReadAloudLogsPage> createState() => _ReadAloudLogsPageState();
}

class _ReadAloudLogsPageState extends State<ReadAloudLogsPage> {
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
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('朗读打卡记录')),
        body: Obx(() => c.busy.value
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                // 学生看到自己的、家长看到孩子 —— 可见范围在服务端 RLS 里。
                // 回放同样走带票的读取端点，家长听到的就是这一段录音。
                child: ReadAloudLogsView(
                  logs: c.logs,
                  title: '全部朗读记录',
                  loadAudio: c.loadAudioBytes,
                ),
              )),
      );
}
