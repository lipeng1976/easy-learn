import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../controllers/point_controller.dart';
import '../../../controllers/student_controller.dart';
import '../../../models/wish_model.dart';
import '../../../utils/date_utils.dart' as date_utils;
import '../../../widgets/point_widgets.dart';
import '../../shared/point_ledger_page.dart';
import '../../../utils/pop_route.dart';
import '../../../design/tokens.dart';

/// 心愿卡的状态外观：主色 + 徽标图标 + 徽标短词。
/// 与家长端同款彩色框语言；徽标短词刻意不同于状态行文案，避免同屏重复。
class _WishVisual {
  const _WishVisual(this.accent, this.icon, this.label);

  final Color accent;
  final IconData icon;
  final String label;
}

class WishTab extends StatelessWidget {
  const WishTab({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<StudentController>();
    final points = PointController.to;

    return Obx(() {
      // 与家长端、服务端 ORDER BY 同一口径：申请的排在前、新的在上。
      // 这里在页面侧排一次，是因为新建心愿会 insert(0) 到本地列表，
      // 不重拉页面时顺序会跟服务端不一致。
      final activeWishes = sortWishesByRequestTimeDesc(
        controller.wishes.where((w) => !w.isArchived).toList(),
      );
      final archivedWishes = sortWishesByRequestTimeDesc(
        controller.wishes.where((w) => w.isArchived).toList(),
      );
      final account = points.account.value;
      final studentId = points.studentId.value;

      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 心愿能不能兑现取决于余额，所以把余额放在心愿列表上面：
          // 孩子看愿望之前先看到自己攒了多少分，「还差多少」才有参照。
          if (studentId.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: PointBalanceCard(
                account: account,
                compact: true,
                onOpenLedger: () => Get.to(
                  () => PointLedgerPage(studentId: studentId),
                ),
              ),
            ),
          Row(
            children: [
              const Text(
                '我的心愿',
                style: TextStyle(fontSize: AppType.titleSize, fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _showCreateWishDialog(context, controller),
                icon: const Icon(Icons.add, size: 14),
                label: const Text('新增心愿', style: TextStyle(fontSize: AppType.labelSize)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...activeWishes.map(
            (wish) => _WishCard(
              wish: wish,
              balance: account.balance,
              onConfirm: () => controller.confirmWish(wish.id),
              onArchive: () => controller.archiveWish(wish.id),
              onRequestRedeem: () => controller.requestWishRedeem(wish.id),
              onCancelRedeem: () => controller.cancelWishRedeem(wish.id),
            ),
          ),
          if (archivedWishes.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text(
              '已归档',
              style: TextStyle(
                fontSize: AppType.bodySize,
                fontWeight: FontWeight.w700,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            ...archivedWishes.map(
              (wish) => _WishCard(wish: wish, archived: true),
            ),
          ],
        ],
      );
    });
  }

  void _showCreateWishDialog(
    BuildContext context,
    StudentController controller,
  ) {
    final titleController = TextEditingController();
    final descController = TextEditingController();
    var isPublic = true.obs;
    var expectedDate = Rx<DateTime?>(null);

    Get.dialog(
      AlertDialog(
        title: const Text('新增心愿'),
        content: Obx(() {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(
                    labelText: '心愿标题',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '心愿描述',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: DateTime.now().add(const Duration(days: 1)),
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (picked != null) {
                      expectedDate.value = picked;
                    }
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '预期时间',
                      border: OutlineInputBorder(),
                      suffixIcon: Icon(Icons.calendar_today, size: 20),
                    ),
                    child: Text(
                      expectedDate.value != null
                          ? date_utils.DateUtilsX.formatChineseDate(
                              expectedDate.value!,
                            )
                          : '选择心愿预期完成日期',
                      style: TextStyle(
                        color: expectedDate.value != null
                            ? AppColors.text
                            : AppColors.textMuted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => expectedDate.value = null,
                    child: const Text('清除日期', style: TextStyle(fontSize: AppType.labelSize)),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('公开给家长'),
                  value: isPublic.value,
                  onChanged: (v) => isPublic.value = v,
                ),
              ],
            ),
          );
        }),
        actions: [
          TextButton(onPressed: () => popRoute(context), child: const Text('取消')),
          ElevatedButton(
            onPressed: () {
              if (titleController.text.trim().isEmpty) return;
              controller.addWish(
                title: titleController.text.trim(),
                description: descController.text.trim(),
                isPublic: isPublic.value,
                expectedDate: expectedDate.value,
              );
              popRoute(context);
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }
}

class _WishCard extends StatelessWidget {
  final WishModel wish;
  final int balance;
  final VoidCallback? onConfirm;
  final VoidCallback? onArchive;
  final VoidCallback? onRequestRedeem;
  final VoidCallback? onCancelRedeem;
  final bool archived;

  const _WishCard({
    required this.wish,
    this.balance = 0,
    this.onConfirm,
    this.onArchive,
    this.onRequestRedeem,
    this.onCancelRedeem,
    this.archived = false,
  });

  /// 卡片配色：与家长端同口径（橙=待处理、红=逾期、绿=已了结、蓝=在等）。
  /// 徽标短词刻意与状态行文案不同，避免同屏出现两遍同一句话。
  _WishVisual _wishVisual(WishModel wish, {required bool archived, int? diff}) {
    if (archived) {
      return const _WishVisual(AppColors.textMuted, Icons.archive_outlined, '归档');
    }
    if (wish.isRedeemed) {
      return const _WishVisual(
        AppColors.success,
        Icons.check_circle_outline,
        '达成',
      );
    }
    final bothConfirmed = wish.parentConfirmed && wish.studentConfirmed;
    if (diff != null && diff < 0 && !bothConfirmed) {
      return const _WishVisual(AppColors.danger, Icons.event_busy, '逾期');
    }
    if (wish.isRedeemPending) {
      return const _WishVisual(
        AppColors.warning,
        Icons.hourglass_top,
        '申请中',
      );
    }
    if (!wish.studentConfirmed) {
      return const _WishVisual(AppColors.primary, Icons.schedule, '待确认');
    }
    if (!wish.parentConfirmed) {
      return const _WishVisual(
        AppColors.accent,
        Icons.pending_outlined,
        '等家长',
      );
    }
    return const _WishVisual(
      AppColors.success,
      Icons.verified_outlined,
      '闭环',
    );
  }

  Widget _buildBadge(_WishVisual visual) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: visual.accent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(visual.icon, size: 11, color: visual.accent),
          const SizedBox(width: 3),
          Text(
            visual.label,
            style: TextStyle(
              fontSize: AppType.captionSize,
              fontWeight: FontWeight.w800,
              color: visual.accent,
            ),
          ),
        ],
      ),
    );
  }

  /// 紧凑小按钮：把内边距/最小高度压下来，字号放在 Text 上以保留主题字体。
  Widget _compactAction(String text, VoidCallback? onPressed, {bool filled = false}) {
    final label = Text(
      text,
      style: const TextStyle(fontSize: AppType.captionSize, fontWeight: FontWeight.w600),
    );
    return filled
        ? ElevatedButton(
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(0, 26),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onPressed,
            child: label,
          )
        : TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(0, 26),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onPressed,
            child: label,
          );
  }

  @override
  Widget build(BuildContext context) {
    final bothConfirmed = wish.parentConfirmed && wish.studentConfirmed;
    // 取到局部变量才能让 Dart 把可空类型收窄 —— 直接访问 `wish.expectedDate`
    // 是字段读取，判过 null 也不会被提升。
    final expectedDate = wish.expectedDate;
    final hasExpectedDate = expectedDate != null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expected = expectedDate == null
        ? null
        : DateTime(
            expectedDate.year,
            expectedDate.month,
            expectedDate.day,
          );
    final diff = expected?.difference(today).inDays;

    Color? dateColor;
    String? dateLabel;
    // 已兑现的心愿不该再催逾期：它已经实现了，日期只是历史。
    // 与家长端 `_buildExpectedDateRow` 同一口径。
    if (diff != null && !archived && !bothConfirmed && !wish.isRedeemed) {
      if (diff < 0) {
        dateColor = AppColors.danger;
        dateLabel = '已逾期 ${-diff} 天';
      } else if (diff == 0) {
        dateColor = AppColors.warning;
        dateLabel = '今天到期';
      } else if (diff <= 3) {
        dateColor = AppColors.warning;
        dateLabel = '还有 $diff 天';
      } else {
        dateColor = AppColors.textMuted;
        dateLabel = '还有 $diff 天';
      }
    }

    final visual = _wishVisual(wish, archived: archived, diff: diff);

    return Container(
      key: ValueKey('wish-card-${wish.id}'),
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        // 与家长端、计划页同一套彩色框：语义色 8% 叠白卡 + 35% 边框。
        color: Color.alphaBlend(
          visual.accent.withValues(alpha: 0.08),
          AppColors.card,
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: visual.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ① 徽标 + 标题同一行。
          Row(
            children: [
              _buildBadge(visual),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  wish.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: AppType.bodySize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          // ② 描述；空描述不占一行。
          if (wish.description.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              wish.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: AppType.labelSize, height: 1.2),
            ),
          ],
          // ③ 日期 + 逾期标签。
          if (hasExpectedDate) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.event_outlined,
                  size: 12,
                  color: dateColor ?? AppColors.textMuted,
                ),
                const SizedBox(width: 3),
                Text(
                  date_utils.DateUtilsX.formatChineseDate(expectedDate),
                  style: TextStyle(
                    color: dateColor ?? AppColors.textMuted,
                    fontSize: AppType.captionSize,
                  ),
                ),
                if (dateLabel != null) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: (dateColor ?? AppColors.textMuted).withValues(
                        alpha: 0.12,
                      ),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                    child: Text(
                      dateLabel,
                      style: TextStyle(
                        color: dateColor ?? AppColors.textMuted,
                        fontSize: AppType.captionSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
          // ④ 公开范围 + 确认状态。
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                wish.isPublic ? '公开给家长' : '仅自己可见',
                style: const TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
              ),
              const Spacer(),
              if (!archived && !wish.parentConfirmed && !wish.studentConfirmed)
                _compactAction(
                  '确认完成',
                  onConfirm,
                  filled: true,
                )
              else if (!archived &&
                  wish.parentConfirmed &&
                  !wish.studentConfirmed)
                const Text(
                  '等待学生确认',
                  style: TextStyle(color: AppColors.warningText, fontSize: AppType.captionSize),
                )
              else if (!archived &&
                  !wish.parentConfirmed &&
                  wish.studentConfirmed)
                const Text(
                  '等待家长确认',
                  style: TextStyle(color: AppColors.warningText, fontSize: AppType.captionSize),
                )
              else if (!archived && bothConfirmed)
                Row(
                  children: [
                    const Text(
                      '已闭环',
                      style: TextStyle(color: AppColors.successText, fontSize: AppType.captionSize),
                    ),
                    const SizedBox(width: 4),
                    _compactAction('归档', onArchive),
                  ],
                ),
            ],
          ),
          if (!archived) _buildRedeemRow(),
        ],
      ),
    );
  }

  /// 积分兑换这一行。
  ///
  /// 申请**不扣分**，只是告诉家长「我想兑这个」；扣分发生在家长确认兑现时。
  /// 所以这里余额不够时按钮直接禁用 —— 让孩子点进一个必然失败的操作，
  /// 不如把「还差多少」摆在眼前。
  Widget _buildRedeemRow() {
    if (!wish.needsPoints) return const SizedBox.shrink();

    const divider = SizedBox(height: 4);

    if (wish.isRedeemed) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          divider,
          Row(
            children: [
              Icon(Icons.check_circle, size: 14, color: AppColors.success),
              SizedBox(width: 4),
              Text(
                '已兑现',
                style: TextStyle(color: AppColors.successText, fontSize: AppType.captionSize),
              ),
            ],
          ),
        ],
      );
    }

    if (wish.isRedeemPending) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          divider,
          Row(
            children: [
              const Icon(
                Icons.hourglass_bottom,
                size: 14,
                color: AppColors.warning,
              ),
              const SizedBox(width: 4),
              const Text(
                '已申请兑换，等家长确认',
                style: TextStyle(color: AppColors.warningText, fontSize: AppType.captionSize),
              ),
              const Spacer(),
              _compactAction('撤回申请', onCancelRedeem),
            ],
          ),
        ],
      );
    }

    final missing = wish.pointCost - balance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        divider,
        Row(
          children: [
            const Icon(Icons.stars, size: 14, color: AppColors.primary),
            const SizedBox(width: 4),
            const Text(
              '需要',
              style: TextStyle(color: AppColors.primaryText, fontSize: AppType.captionSize),
            ),
            Text(
              '${wish.pointCost} 分',
              style: const TextStyle(
                color: AppColors.primaryText,
                fontWeight: FontWeight.w600,
                fontSize: AppType.captionSize,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              missing > 0 ? '还差 $missing 分' : '积分已够',
              style: TextStyle(
                fontSize: AppType.captionSize,
                color: missing > 0 ? AppColors.danger : AppColors.success,
              ),
            ),
            const Spacer(),
            if (missing > 0)
              const Text(
                '先去赚分',
                style: TextStyle(color: AppColors.textMuted, fontSize: AppType.captionSize),
              )
            else
              _compactAction('申请兑换', onRequestRedeem, filled: true),
          ],
        ),
        if (wish.isRedeemRejected)
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Text(
              '上次申请没有被同意，积分没有扣除。',
              style: TextStyle(color: AppColors.dangerText, fontSize: AppType.captionSize),
            ),
          ),
      ],
    );
  }
}
