import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../constants/app_colors.dart';
import '../controllers/parent_controller.dart';
import '../repositories/ima_repository.dart';
import '../services/data_api_client.dart';
import '../services/database_service.dart';
import '../design/tokens.dart';

/// 「ima 知识库同步」入口卡（仅云端模式可见）。
///
/// 两处复用这一份，**不是两份**：个人信息页与「我的 > 设置」都挂它。
/// 自包含：自己拉一次状态并展示徽标，点「管理」跳到 `ima_settings_page`。
///
/// 只给一个入口、不在这里展开连接表单 —— 连接要粘贴密钥、展示每个孩子的 KB，
/// 那是另一个完整的交互，去专门的设置页做。
///
/// 🔴 可选能力降级：服务端没开通（`isFeatureEnabled == false`）时整卡不渲染；
/// 状态读不到只留灰字「未知」，不弹红条、不抛错、不拖垮宿主页面。
class ImaSyncCard extends StatefulWidget {
  const ImaSyncCard({super.key});

  @override
  State<ImaSyncCard> createState() => _ImaSyncCardState();
}

class _ImaSyncCardState extends State<ImaSyncCard> {
  ImaStatus? _status;
  bool _loading = true;

  /// 状态读取失败（本地模式 / 断网 / 服务端异常）。
  /// 与「未开启」分开：前者是**不知道**，后者是**知道且没开**。
  bool _failed = false;

  Worker? _studentWorker;

  @override
  void initState() {
    super.initState();
    // ⭐ ima 配置按学生归属：徽标也必须跟着「当前伴学学生」切，
    // 否则父亲给老大配好后，切到没配的老二仍显示「已开启」。
    if (Get.isRegistered<ParentController>()) {
      _studentWorker = ever<String>(
        Get.find<ParentController>().selectedStudentId,
        (_) => unawaited(_load()),
      );
    }
    _load();
  }

  @override
  void dispose() {
    _studentWorker?.dispose();
    super.dispose();
  }

  String? _currentStudentId() {
    if (!Get.isRegistered<ParentController>()) return null;
    final id = Get.find<ParentController>().selectedStudentId.value;
    return id.isEmpty ? null : id;
  }

  Future<void> _load() async {
    // 重读时先把上一次的失败标记清掉，否则「连上了」仍会显示「状态未知」。
    if (mounted && _failed) setState(() => _failed = false);
    try {
      final s =
          await DatabaseService.ima.getStatus(studentId: _currentStudentId());
      if (mounted) setState(() => _status = s);
    } on DataApiException {
      // 状态读不到不阻塞宿主页面 —— 但**必须显式说出来**：
      // 若只是保持 null，`_loading` 已为 false，徽标会永远停在「加载中…」，
      // 「加载完了却还在转」是最容易被读成「卡住了」的假象。
      if (mounted) setState(() => _failed = true);
    } catch (_) {
      // 本地模式 / 网络异常同理：吞掉异常，但留下失败标记。
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  (String, Color) get _badge {
    // 文案只从 [imaStatusLabel] 来，颜色另算 —— 同一语义不许两处各写一遍。
    final s = _status;
    final color = switch (s) {
      null => AppColors.textMuted,
      _ when s.isActive => AppColors.success,
      _ when s.isExpired => AppColors.warning,
      _ => AppColors.textMuted,
    };
    return (imaStatusLabel(_status, failed: _failed), color);
  }

  @override
  Widget build(BuildContext context) {
    // 服务端没开通 ima：这张入口卡整体不出现。
    // 「功能可以没有，但不能出错」—— 不显示一个点进去只会报错的按钮。
    if (_status?.isFeatureEnabled == false) return const SizedBox.shrink();
    final (label, color) = _badge;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'ima 知识库同步',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: AppType.bodySize),
                ),
                const Spacer(),
                if (!_loading)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppRadius.xl),
                    ),
                    child: Text(
                      label,
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '把当前伴学学生的错题档案同步到他自己的 ima 知识库，方便检索与二次学习。'
              '这是可选功能，不开启也能正常使用。',
              style: TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                // 从设置页回来必须重读状态 —— 否则刚连上 ima、返回这里
                // 徽标还写着「未开启」，用户会以为没连成功。
                onPressed: () async {
                  await Get.toNamed('/ima-settings');
                  if (mounted) await _load();
                },
                child: const Text('管理 ima 同步'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
