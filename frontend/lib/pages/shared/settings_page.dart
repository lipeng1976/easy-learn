import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/update_controller.dart';
import '../../design/tokens.dart';
import '../../models/user_model.dart';
import '../../services/app_update_service.dart';
import '../../services/database_service.dart';
import '../../widgets/ima_sync_card.dart';
import '../../widgets/update_widgets.dart';
import '../student/widgets/tts_settings_sheet.dart';

/// 「我的 > 设置」聚合页（2026-12-14 建，2026-12-15 收职责）。
///
/// 分工线：**个人信息页只留「我是谁」**（姓名 / 性别 / 年级学期 / 兴趣 / 简介），
/// 其余全部搬到这里 —— 朗读偏好、账号与安全、ima 知识库同步、版本更新、
/// 测试版本验证、退出登录。
///
/// 🔴 搬过来的是**入口**，不是第二份实现：[ImaSyncCard] 与 `UpdateCard` /
/// `BetaUpdateCard` 的状态逻辑仍只在公共组件里，本页只是换了个调用点；
/// 账号安全与退出登录两张卡原本就长在个人信息页上，这里是原样迁移。
///
/// 「退出登录」刻意排在**最底部**：它是危险动作，按通用约定放最后 ——
/// 跟「账号与安全」这类常看常改的条目分开，避免一进设置页就误触。
/// 它仍然在第一屏之后紧接着，滑到底就能看到，不是藏起来。
/// 卡片自己写清要退出哪个账号，并有第二次确认，详见 [_SignOutCard]。
///
/// ima 对老师隐藏：老师没有伴学学生，ima 配置按学生归属，给它一个空壳只是
/// 制造困惑。其余各项对三端一致。
///
/// ## 为什么是 [StatefulWidget]
///
/// [_SignOutCard] 的确认框要弹对话框，弹框需要 `Navigator.of(context)`。
/// 那张卡自己持有 `State`，用的是 `State.context`，不受本层重建影响 ——
/// 本层只负责把账号数据交给它。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    // 6e6b676 的教训：**没有 AuthController 时不能碰它**。这个页面会被
    // `MaterialApp(home: SettingsPage())` 直接装进测试里，那种环境下
    // 根本没有登录态，直接 `Get.find` 会抛「not found」。
    final auth = Get.isRegistered<AuthController>()
        ? Get.find<AuthController>()
        : null;
    final user = auth?.currentUser.value;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          if (user != null) ...[
            // 默认孩子的入口在「伴学结伴」已结伴列表：那里本来就列着所有孩子，
            // 直接点星标指定，比在设置页另起一张卡更顺手。
            _AccountSecurityCard(
              phone: user.phone,
              hasPhone: user.hasPhone,
              hasPassword: user.hasPassword,
              smsEnabled: auth!.smsEnabled,
            ),
            const SizedBox(height: 16),
          ],
          // 朗读偏好：设一次就记住，不绑讲解的某一道题。
          const TtsSettingsTile(),
          const SizedBox(height: 16),
          // ima 同步：老师无伴学学生，不给空壳入口；本地模式由卡片自己降级。
          if (DatabaseService.isCloud && user?.role != 'teacher') ...[
            const ImaSyncCard(),
            const SizedBox(height: 16),
          ],
          // 版本更新 + 测试版本验证：卡片自己判断有没有包，没有就渲染成空，
          // 不显示一个点了没反应的按钮。
          const UpdateCard(),
          // 🔴 测试包**只能**从这张卡升级：启动检查永远只查正式清单
          // （`main.dart` 那条硬规矩），而正式清单可能比测试包旧 —— 那时上面
          // 那张卡会显示「已是最新」且按钮是灰的。少了这一张，测试包就彻底
          // 没有升级入口，而且不报任何错。
          if (UpdateController.currentChannel == UpdateChannel.beta) ...[
            const SizedBox(height: 16),
            const BetaUpdateCard(),
          ],
          if (user != null) ...[
            const SizedBox(height: 16),
            // 危险动作置底（见文件头注释）：不当成常看常改的设置项。
            _SignOutCard(name: user.name, phone: user.phone, role: user.role),
          ],
        ],
      ),
    );
  }
}

/// 「账号与安全」：登录方式的**现状**与**预留入口**。
///
/// 它需要身份上下文（`currentUser`）才能说清楚三件事：手机号打码后展示、
/// 有没有设过密码、改密码该走哪条路 —— 所以实例化收在 `user != null` 分支里。
///
/// 注意文案的分支来自**账号数据**（[UserModel.hasPassword]），
/// 不是来自环境：微信建号没有密码，对它说「重置密码」是错的 ——
/// 用户会先怀疑自己忘了什么，再发现原来从来没设过。
class _AccountSecurityCard extends StatelessWidget {
  const _AccountSecurityCard({
    required this.phone,
    required this.hasPhone,
    required this.hasPassword,
    required this.smsEnabled,
  });

  final String phone;
  final bool hasPhone;
  final bool hasPassword;
  final bool smsEnabled;

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '账号与安全',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: AppType.bodySize),
            ),
            const SizedBox(height: 12),
            _AccountRow(
              label: '登录手机号',
              value: hasPhone ? UserModel.maskPhone(phone) : '未绑定手机号',
            ),
            const SizedBox(height: 8),
            _AccountRow(
              label: '登录密码',
              value: hasPassword ? '已设置' : '未设置（微信登录创建）',
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                // 入口一直可点，页面会说明为什么现在用不了。
                // 灰掉它、或者干脆不显示，就没人记得这里少了一个功能。
                onPressed: hasPhone
                    ? () => Get.toNamed('/forgot-password', arguments: phone)
                    : null,
                child: Text(hasPassword ? '修改密码' : '设置密码'),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              hasPhone
                  ? (smsEnabled
                        ? '修改密码需要通过手机号短信验证码验证。'
                        : '修改密码需要通过手机号短信验证码验证；'
                              '短信服务尚未接入，暂时无法使用。')
                  : '未绑定手机号，暂时无法通过短信修改密码。',
              style: const TextStyle(fontSize: AppType.bodySize, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 88,
          child: Text(
            label,
            style: const TextStyle(color: AppColors.textMuted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// 「退出登录」。
///
/// 刻意**不和「修改密码」并排**：一个是把设置改掉，另一个会丢掉本机登录态 ——
/// 两者误点的代价不对等（改密码点错了没损失，退出点错了要重新登录，
/// 云端模式下还要重输密码）。所以它单独一张卡、单独一次确认。
///
/// 卡片上写清楚**要退出哪个账号**：同一台设备上家长和学生轮流登录是常态，
/// 只说「退出登录」的话，用户没法确认自己要走的不是孩子那个号 ——
/// 而这个动作会连带清掉本机的登录凭证。
class _SignOutCard extends StatefulWidget {
  const _SignOutCard({
    required this.name,
    required this.phone,
    required this.role,
  });

  final String name;
  final String phone;
  final String role;

  @override
  State<_SignOutCard> createState() => _SignOutCardState();
}

class _SignOutCardState extends State<_SignOutCard> {
  /// 请求在飞的时候禁用按钮。连点两次会多发一次登出请求，第二次必然
  /// 401 然后被吞掉 —— 结果是对的，但按钮会闪两下，看起来像没点中。
  bool _busy = false;

  String get _roleLabel => widget.role == 'parent' ? '家长' : '学生';

  String get _identity {
    final phone = widget.phone.isEmpty
        ? '（未绑定手机号）'
        : '（${UserModel.maskPhone(widget.phone)}）';
    return '${widget.name} · $_roleLabel$phone';
  }

  Future<void> _confirm() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出登录？'),
        content: Text(
          '将退出当前账号：$_identity\n\n'
          '本机保存的登录凭证会被清除，下次进入需要重新登录。'
          '已同步到服务端的作业与照片不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            // 对话框里这一颗才是「真退」，所以用危险色；卡片上那颗只是入口。
            style: TextButton.styleFrom(foregroundColor: AppColors.dangerText),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    // 跳转由 [AuthController.logout] 负责（它会先吊销服务端会话、再清本地
    // 凭证、最后才 `offAllNamed`）。这里 await 它，只是为了把按钮按住 ——
    // 用户在这几百毫秒里连点，就是上面那个「闪两下」的来源。
    await Get.find<AuthController>().logout();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '退出当前账号',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: AppType.bodySize),
            ),
            const SizedBox(height: 8),
            Text(
              '当前登录：$_identity',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _confirm,
                icon: const Icon(Icons.logout, size: 18),
                label: Text(_busy ? '正在退出…' : '退出登录'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.dangerText,
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '换账号（比如家长改成孩子的号）走这里。'
              '退出只清本机的登录凭证，服务端的数据不会被删。',
              style: TextStyle(fontSize: AppType.bodySize, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// ima 同步卡已提到 [ImaSyncCard]（`widgets/ima_sync_card.dart`）：
/// 状态逻辑只有一份。本页是它当前**唯一**的实例化点 —— 卡片自己
/// `Get.toNamed('/ima-settings')` 跳进 [ImaSettingsPage]，后者用
/// `Get.isRegistered` 复用同一个 `ImaController`，两边不会各持一份状态。
///
/// 「提到公共组件」而不是「搬过来第二份」：迁移前后状态逻辑都在
/// `widgets/ima_sync_card.dart` 里，本页只是换了个调用点。
