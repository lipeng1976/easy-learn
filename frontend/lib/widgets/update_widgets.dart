import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/update_controller.dart';
import '../services/app_update_service.dart';
import '../design/tokens.dart';

/// 个人页的「版本更新」入口。
///
/// 卡片**始终显示**：用户要能在菜单里一眼找到升级入口。按钮则只在真的有
/// 新版时可点，没新版时灰着 —— 既不误导「点了会检查」，也不给一个只会
/// 回「已是最新」的空按钮。
class UpdateCard extends StatefulWidget {
  const UpdateCard({super.key});

  @override
  State<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends State<UpdateCard> {
  final controller = Get.put(UpdateController());
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    // 启动时那次检查已经拿到新版就别再查：这里若网络抖一下把 info 清空，
    // 按钮会无故变灰，用户明明看到过提醒却点不动。
    if (controller.hasUpdate) {
      _checked = true;
      return;
    }
    // 静默预检一次：只决定按钮能不能点，不弹窗（启动提醒由 main 里那次负责）。
    controller.check(showSpinner: false).then((_) {
      if (!mounted) return;
      setState(() => _checked = true);
    });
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
            Row(
              children: [
                const Icon(Icons.system_update, size: 22),
                const SizedBox(width: 8),
                const Text('版本更新', style: TextStyle(fontWeight: FontWeight.w800, fontSize: AppType.bodySize)),
                const Spacer(),
                Text(
                  UpdateController.currentVersionName,
                  style: const TextStyle(color: Colors.grey, fontSize: AppType.labelSize),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // 文案和按钮必须在同一个 Obx 里：检查是别处（启动/本卡片 initState）
            // 触发的，info 一变就要一起重绘，不能让「发现新版本」和灰按钮并存。
            Obx(() {
              final phase = controller.phase.value;
              final hasUpdate = controller.hasUpdate;
              final latest = controller.info.value;
              // 没有新版本时按钮必须灰着：这个按钮的语义是「去升级」，
              // 不是「再查一次」。想重新检查，退出个人页再进来（initState 会查）。
              final canUpdate = hasUpdate
                  && phase != UpdatePhase.checking
                  && phase != UpdatePhase.downloading;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!_checked)
                    const Text('正在检查更新…', style: TextStyle(color: Colors.grey))
                  else if (hasUpdate)
                    Text(
                      '发现新版本 ${latest?.versionName ?? ''}，建议更新后使用。',
                      style: const TextStyle(color: Colors.green),
                    )
                  else
                    const Text('当前已是最新版本。更新包只在本机部署上提供。'),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: canUpdate ? () => showUpdateDialog(context, controller) : null,
                      child: Text(phase == UpdatePhase.downloading ? '下载中…' : '检查更新'),
                    ),
                  ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// 更新确认弹窗：把「是否升级」的选择权留给用户，绝不自动下载或安装。
void showUpdateDialog(
  BuildContext context,
  UpdateController controller, {
  bool isBeta = false,
}) {
  final info = controller.info.value;
  if (info == null) return;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => UpdateDialog(controller: controller, info: info, isBeta: isBeta),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.controller,
    required this.info,
    this.isBeta = false,
  });

  final UpdateController controller;
  final UpdateInfo info;
  final bool isBeta;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  DownloadedApk? _downloaded;
  bool _installAttempted = false;

  Future<void> _start() async {
    final apk = await widget.controller.downloadAndInstall();
    if (!mounted) return;
    if (apk == null) return;
    setState(() => _downloaded = apk);

    if (!widget.controller.canInstallApk) return;
    final ok = await widget.controller.install(apk);
    if (!mounted) return;
    setState(() => _installAttempted = true);
    if (ok && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AlertDialog(
      title: Text(widget.isBeta
          ? '测试版本 ${widget.info.versionName}'
          : '发现新版本 ${widget.info.versionName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.info.changelog.isEmpty ? '修复了一些问题，优化了体验。' : widget.info.changelog),
            if (widget.isBeta)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  '这是测试版本，仅用于验证，不会自动提示其他客户端升级。',
                  style: TextStyle(fontSize: AppType.labelSize, color: Colors.orange),
                ),
              ),
            const SizedBox(height: 10),
            Text(
              '大小 ${(widget.info.size / 1024 / 1024).toStringAsFixed(1)} MB · 下载后可以自己决定是否安装。',
              style: const TextStyle(fontSize: AppType.labelSize, color: Colors.grey),
            ),
            Obx(() {
              if (c.phase.value != UpdatePhase.downloading && c.progress.value == 0) {
                return const SizedBox.shrink();
              }
              final p = c.progress.value;
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  children: [
                    LinearProgressIndicator(value: p == 0 ? null : p),
                    const SizedBox(height: 4),
                    Text('${(p * 100).round()}%', style: const TextStyle(fontSize: AppType.captionSize)),
                  ],
                ),
              );
            }),
            Obx(() {
              final msg = c.message.value;
              return msg.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(msg, style: const TextStyle(color: Colors.red, fontSize: AppType.labelSize)),
                    );
            }),
            if (_downloaded != null && _installAttempted)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SelectableText(
                  '系统安装器没能拉起。APK 已下载到：\n${_downloaded!.path}\n'
                  '可以打开文件管理器手动点击安装。',
                  style: const TextStyle(fontSize: AppType.labelSize),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('稍后'),
        ),
        Obx(() {
          final busy = c.phase.value == UpdatePhase.downloading;
          return FilledButton(
            onPressed: busy || _downloaded != null ? null : _start,
            child: Text(busy ? '下载中…' : (_downloaded == null ? '下载并更新' : '已下载')),
          );
        }),
      ],
    );
  }
}

/// 个人页的「测试版本验证」入口。
///
/// 🔴 与 [UpdateCard] 的硬区别：**initState 一个请求都不发**。
/// 启动时 `main.dart` 只查正式通道；测试通道只有用户手工点这里才会被请求，
/// 也绝不弹启动提醒。这条由 `update_card_test.dart` 的调用计数判据盯着。
class BetaUpdateCard extends StatefulWidget {
  const BetaUpdateCard({super.key, this.controller});

  /// 测试注入用；为空时注册一个 tag='beta' 的独立实例。
  final UpdateController? controller;

  @override
  State<BetaUpdateCard> createState() => _BetaUpdateCardState();
}

class _BetaUpdateCardState extends State<BetaUpdateCard> {
  late final UpdateController controller;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      controller = widget.controller!;
    } else if (Get.isRegistered<UpdateController>(tag: 'beta')) {
      controller = Get.find<UpdateController>(tag: 'beta');
    } else {
      controller = Get.put(UpdateController(channel: UpdateChannel.beta), tag: 'beta');
    }
    // 刻意不 check()：测试版本不提示、不预检。
  }

  Future<void> _check() async {
    final result = await controller.check();
    if (!mounted) return;
    setState(() => _checked = true);
    if (result.hasNewerThan(UpdateController.currentVersionCode)) {
      showUpdateDialog(context, controller, isBeta: true);
    }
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
            Row(
              children: [
                const Icon(Icons.science_outlined, size: 22),
                const SizedBox(width: 8),
                const Text('测试版本验证',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: AppType.bodySize)),
                const Spacer(),
                Text(
                  UpdateController.currentVersionName,
                  style: const TextStyle(color: Colors.grey, fontSize: AppType.labelSize),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Obx(() {
              final phase = controller.phase.value;
              final hasUpdate = controller.hasUpdate;
              final latest = controller.info.value;
              final busy =
                  phase == UpdatePhase.checking || phase == UpdatePhase.downloading;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    !_checked
                        ? '测试版本不会自动提示。点下面的按钮才会检查。'
                        : hasUpdate
                            ? '发现测试版本 ${latest?.versionName ?? ''}，可手工升级。'
                            : '暂无测试版本（或当前已是最新测试版）。',
                    style: TextStyle(
                      color: _checked && hasUpdate ? Colors.green : Colors.grey,
                    ),
                  ),
                  if (controller.message.value.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(controller.message.value,
                          style: const TextStyle(color: Colors.red, fontSize: AppType.labelSize)),
                    ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: busy ? null : _check,
                      child: Text(
                          phase == UpdatePhase.checking ? '正在检查…' : '检查测试版本'),
                    ),
                  ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }
}
