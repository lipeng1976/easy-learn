import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../models/wish_model.dart';
import '../../../controllers/parent_controller.dart';
import '../../../utils/date_utils.dart' as date_utils;
import '../../../utils/pop_route.dart';
import '../../../widgets/int_input_dialog.dart';
import '../../../design/tokens.dart';

/// 心愿卡的状态外观：主色 + 徽标图标 + 徽标短词。
/// 三样绑在一起，避免出现「红框绿字」这种自相矛盾的配色。
class _WishVisual {
  const _WishVisual(this.accent, this.icon, this.label);

  final Color accent;
  final IconData icon;
  final String label;
}

class WishesParentTab extends StatelessWidget {
  const WishesParentTab({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ParentController>();

    return Obx(() {
      // 统一按「申请兑现时间」排序：服务端 ORDER BY 已是这个口径，这里再排一次
      // 是为了盖住多孩子拼接、以及新申请进来后列表没重拉的情况。
      final activeWishes = sortWishesByRequestTimeDesc(
        controller.visibleWishes.where((w) => !w.isArchived).toList(),
      );
      final balance = controller.points.account.value.balance;
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        children: [
          Row(
            children: [
              const Text(
                '公开心愿',
                style: TextStyle(fontSize: AppType.titleSize, fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              // 家长在这里做定价与兑现决定，得先看得见孩子有多少分，
              // 否则「够不够扣」只能靠猜。
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.stars, size: 12, color: AppColors.primary),
                    const SizedBox(width: 4),
                    Text(
                      '孩子有 $balance 分',
                      style: const TextStyle(
                        color: AppColors.primaryText,
                        fontSize: AppType.captionSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (activeWishes.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text(
                  '孩子还没有公开的心愿',
                  style: TextStyle(color: AppColors.textMuted),
                ),
              ),
            ),
          ...activeWishes.map((wish) {
            final visual = _wishVisual(wish);
            return Container(
              key: ValueKey('wish-card-${wish.id}'),
              margin: const EdgeInsets.only(bottom: 7),
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 7,
              ),
              decoration: BoxDecoration(
                // 与计划页 PlanTile 同一套彩色框：语义色 8% 叠白卡 +
                // 35% 边框。不用纯色块，正文是深灰，纯色一重对比度就掉。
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
                  // ① 徽标 + 标题同一行：标题不再独占一整行。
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
                  // ③ 日期 + 积分合并一行（Wrap 窄屏自动折行）。
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (wish.expectedDate != null)
                        _buildExpectedDateRow(wish),
                      _buildCostChip(wish),
                    ],
                  ),
                  // ④ 状态与操作。
                  const SizedBox(height: 6),
                  _buildStatusRow(context, controller, wish),
                ],
              ),
            );
          }),
        ],
      );
    });
  }

  /// 心愿距到期日的天数：无到期日 null，当天 0，逾期为负。
  /// 徽标配色与日期行共用，避免两处逾期口径漂移。
  int? _daysUntilExpected(dynamic wish) {
    final expected = wish.expectedDate;
    if (expected == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return DateTime(
      expected.year,
      expected.month,
      expected.day,
    ).difference(today).inDays;
  }

  /// 卡片主色 / 徽标：按「家长现在要不要做事」分，与计划页 PlanTile 同一套
  /// 语义色（橙=待处理、红=逾期、绿=已了结、蓝/青=在等对方）。
  ///
  /// 徽标文字刻意与状态行文案不同（`申请兑现` ≠ `孩子申请兑现`、`达成` ≠
  /// `已兑现`）—— 否则同屏出现两遍，既啰嗦又会让按文案找控件的判据失效。
  _WishVisual _wishVisual(dynamic wish) {
    if (wish.isRedeemPending) {
      return const _WishVisual(
        AppColors.warning,
        Icons.hourglass_top,
        '申请兑现',
      );
    }
    if (wish.isRedeemed) {
      return const _WishVisual(
        AppColors.success,
        Icons.check_circle_outline,
        '达成',
      );
    }
    final bothConfirmed = wish.parentConfirmed && wish.studentConfirmed;
    final diff = _daysUntilExpected(wish);
    if (diff != null && diff < 0 && !bothConfirmed) {
      return const _WishVisual(AppColors.danger, Icons.event_busy, '逾期');
    }
    if (!wish.parentConfirmed) {
      return const _WishVisual(AppColors.primary, Icons.schedule, '待确认');
    }
    if (!wish.studentConfirmed) {
      return const _WishVisual(
        AppColors.accent,
        Icons.pending_outlined,
        '待学生',
      );
    }
    return const _WishVisual(
      AppColors.success,
      Icons.verified_outlined,
      '闭环',
    );
  }

  /// 与计划页 PlanTile 左上角同款小徽标：语义色 16% 底 + 圆角 8 + 小图标。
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

  /// 定价状态。
  Widget _buildCostChip(dynamic wish) {
    final cost = (wish.pointCost as int?) ?? 0;
    final text = cost > 0 ? '兑现需要 $cost 积分' : '不需要积分';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: (cost > 0 ? AppColors.warning : AppColors.success).withValues(
          alpha: 0.12,
        ),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: cost > 0 ? AppColors.warning : AppColors.success,
          fontSize: AppType.captionSize,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// 紧凑按钮：判据按 ElevatedButton / OutlinedButton / TextButton 的
  /// **类型**找控件，类型不能换；只把内边距、最小高度和触摸区压下来，
  /// 让一行操作从 ~40px 降到 ~28px，卡片才真正矮得下来。
  ButtonStyle get _compactButton => ElevatedButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    minimumSize: const Size(0, 28),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    // 字号放在按钮 child 的 Text 上（见 _compactButtonText）：
    // ButtonStyle.textStyle 会整块替换主题字体，中文在部分环境会变方块。
  );

  Widget _compactButtonText(String text) => Text(
    text,
    style: const TextStyle(fontSize: AppType.labelSize, fontWeight: FontWeight.w600),
  );

  Widget _buildStatusRow(
    BuildContext context,
    ParentController controller,
    dynamic wish,
  ) {
    // 兑换申请优先显示 —— 孩子正等着，这是唯一需要家长立刻做决定的事。
    if (wish.isRedeemPending) {
      final cost = (wish.pointCost as int?) ?? 0;
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text(
            '孩子申请兑现',
            style: TextStyle(color: AppColors.warningText, fontSize: AppType.labelSize),
          ),
          ElevatedButton(
            style: _compactButton,
            onPressed: () async {
              final result = await controller.approveWishRedeem(wish.id);
              Get.snackbar(result.ok ? '已兑现' : '还不能兑现', result.message);
            },
            child: _compactButtonText(
              cost > 0 ? '同意并扣 $cost 分' : '同意兑现',
            ),
          ),
          OutlinedButton(
            style: _compactButton,
            onPressed: () => _confirmReject(context, controller, wish),
            child: _compactButtonText('拒绝'),
          ),
        ],
      );
    }

    if (wish.isRedeemed) {
      return Row(
        children: const [
          Icon(Icons.check_circle, size: 14, color: AppColors.success),
          SizedBox(width: 4),
          Text(
            '已兑现',
            style: TextStyle(color: AppColors.successText, fontSize: AppType.labelSize),
          ),
        ],
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!wish.parentConfirmed)
          const Text(
            '待家长确认',
            style: TextStyle(color: AppColors.warningText, fontSize: AppType.labelSize),
          )
        else if (!wish.studentConfirmed)
          const Text(
            '等待学生确认',
            style: TextStyle(color: AppColors.warningText, fontSize: AppType.labelSize),
          )
        else
          const Text(
            '已闭环',
            style: TextStyle(color: AppColors.successText, fontSize: AppType.labelSize),
          ),
        if (wish.studentConfirmed && wish.isRedeemRejected)
          const Text(
            '上次申请已拒绝',
            style: TextStyle(color: AppColors.dangerText, fontSize: AppType.labelSize),
          ),
        // 定价：家长单方决定，孩子还没申请前都能改。
        // 申请之后藏起来 —— 否则会出现「按 30 分攒够了，家长改成 50」。
        if (!wish.isRedeemPending)
          TextButton(
            style: _compactButton,
            onPressed: () => _editCost(context, controller, wish),
            child: _compactButtonText('设置积分'),
          ),
        if (!wish.parentConfirmed)
          ElevatedButton(
            style: _compactButton,
            onPressed: () => controller.confirmWish(wish.id),
            child: _compactButtonText('确认已实现'),
          ),
      ],
    );
  }

  Future<void> _editCost(
    BuildContext context,
    ParentController controller,
    dynamic wish,
  ) async {
    final value = await showIntInputDialog(
      title: '设置兑换积分',
      initial: (wish.pointCost as int?) ?? 0,
      label: '需要的积分',
      hint: '孩子申请兑现、你确认之后才会扣分。填 0 表示这个心愿不消耗积分。',
      // 心愿定价不设上限，也不显示「范围 x – y 分」那一行。
      max: null,
      // 清空输入框 = 0 = 不消耗积分。这是这个弹窗原本的口径，原样保留。
      emptyValue: 0,
    );
    if (value == null) return;
    await controller.setWishPointCost(wish.id as String, value);
  }

  Future<void> _confirmReject(
    BuildContext context,
    ParentController controller,
    dynamic wish,
  ) async {
    // 弹窗**直接返回理由文本**，而不是「确认了没有」再回头去读它内部那个
    // `TextEditingController`：那个控制器随弹窗一起销毁，出来之后再读就晚了。
    final reason = await Get.dialog<String>(const _RejectRedeemDialog());
    if (reason == null) return; // 取消
    await controller.rejectWishRedeem(wish.id as String, reason: reason);
  }

  Widget _buildExpectedDateRow(dynamic wish) {
    final diff = _daysUntilExpected(wish) ?? 0;
    final bothConfirmed = wish.parentConfirmed && wish.studentConfirmed;

    Color? color;
    String? label;
    // 已兑现 = 已实现，不再催逾期。与学生端 `_WishCard` 同一口径。
    if (!bothConfirmed && !wish.isRedeemed) {
      if (diff < 0) {
        color = AppColors.danger;
        label = '已逾期 ${-diff} 天';
      } else if (diff == 0) {
        color = AppColors.warning;
        label = '今天到期';
      } else if (diff <= 3) {
        color = AppColors.warning;
        label = '还有 $diff 天';
      } else {
        color = AppColors.textMuted;
        label = '还有 $diff 天';
      }
    } else {
      color = AppColors.textMuted;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.event_outlined, size: 12, color: color),
        const SizedBox(width: 3),
        Text(
          date_utils.DateUtilsX.formatChineseDate(wish.expectedDate),
          style: TextStyle(color: color, fontSize: AppType.captionSize),
        ),
        if (label != null) ...[
          const SizedBox(width: 5),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: AppType.captionSize,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 「拒绝这次兑换」弹窗。
///
/// 做成 `StatefulWidget` 的理由与 `showIntInputDialog` 完全相同：输入框控制器
/// 必须由**还活着的 State** 持有（原写法是 `await Get.dialog(...)` 之后
/// 立刻 `dispose()`，而那个 Future 在 `pop()` 的瞬间就完成了，弹窗还要再走
/// 一段退场动画 —— 于是控制器在弹窗尚未消失时就被销毁，debug 下抛
/// `A TextEditingController was used after being disposed`，**取消和确定都会**）。
///
/// 它比通用数字弹窗多一条：返回的是**理由文本**而不是「确认了没有」，
/// 这样调用方不必在弹窗销毁之后再去读一个已经没了的控制器。
/// 取消返回 `null`；确定返回理由（**可能为空串**，空串是合法的「不写说明」）。
class _RejectRedeemDialog extends StatefulWidget {
  const _RejectRedeemDialog();

  @override
  State<_RejectRedeemDialog> createState() => _RejectRedeemDialogState();
}

class _RejectRedeemDialogState extends State<_RejectRedeemDialog> {
  final TextEditingController _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('拒绝这次兑换？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '积分不会扣除，孩子可以再申请。',
            style: TextStyle(color: AppColors.textMuted, fontSize: AppType.labelSize),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            decoration: const InputDecoration(
              labelText: '说明（可选）',
              hintText: '例如：这个月已经去过一次了',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => popRoute<String>(context),
          child: const Text('取消'),
        ),
        ElevatedButton(
          onPressed: () => popRoute<String>(context, _reason.text.trim()),
          child: const Text('确定拒绝'),
        ),
      ],
    );
  }
}
