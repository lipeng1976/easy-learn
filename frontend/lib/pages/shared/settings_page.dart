import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/update_controller.dart';
import '../../services/app_update_service.dart';
import '../../services/database_service.dart';
import '../../widgets/ima_sync_card.dart';
import '../../widgets/update_widgets.dart';
import '../student/widgets/tts_settings_sheet.dart';

/// 「我的 > 设置」聚合页（2026-12-14）。
///
/// 把原先散在个人信息页的四项设置收进一处：朗读偏好、ima 知识库同步、
/// 版本更新、测试版本验证。**四张卡一行没改**，都复用原来的公共组件 ——
/// 尤其是 [ImaSyncCard] 和 `UpdateCard` / `BetaUpdateCard`，状态逻辑只有一份。
///
/// 🔴 个人信息页仍保留这四项（家长 / 老师从那里进），这里不是把它们搬走，
/// 是学生从「我的」tab 进设置的另一条路。两处指向同一实现，不会各自漂移。
///
/// ima 对老师隐藏：老师没有伴学学生，ima 配置按学生归属，给它一个空壳只是
/// 制造困惑。其余三项对三端一致。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final role = Get.isRegistered<AuthController>()
        ? Get.find<AuthController>().currentUser.value?.role
        : null;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          // 朗读偏好：设一次就记住，不绑讲解的某一道题。
          const TtsSettingsTile(),
          const SizedBox(height: 16),
          // ima 同步：老师无伴学学生，不给空壳入口；本地模式由卡片自己降级。
          if (DatabaseService.isCloud && role != 'teacher') ...[
            const ImaSyncCard(),
            const SizedBox(height: 16),
          ],
          // 版本更新 + 测试版本验证：卡片自己判断有没有包，没有就渲染成空，
          // 不显示一个点了没反应的按钮。
          const UpdateCard(),
          if (UpdateController.currentChannel == UpdateChannel.beta) ...[
            const SizedBox(height: 16),
            const BetaUpdateCard(),
          ],
        ],
      ),
    );
  }
}
