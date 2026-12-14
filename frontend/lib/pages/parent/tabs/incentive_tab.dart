import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/parent_tab.dart';
import '../../../controllers/parent_controller.dart';
import 'points_tab.dart';
import 'wishes_parent_tab.dart';
import '../../../design/tokens.dart';

/// 「激励」tab：心愿申请与积分余额是同一个闭环，页内两态。
///
/// 5→4 之前它们是「心愿」「积分」两个一级页签，家长要在「够不够扣」
/// 和「要不要同意」之间来回切。现在一屏内切换，两个原页面组件
/// [WishesParentTab] / [PointsTab] **一行未删**，判分、扣分、定价逻辑
/// 全部沿用，这里只做容器。
///
/// 当前态放在 `ParentController.incentivePanel` 而不是本页 `setState`：
/// 点「孩子申请兑现」通知要直接落到心愿那一态，只切到本页却停在积分态，
/// 家长还是看不到要处理的事。
class IncentiveTab extends StatelessWidget {
  const IncentiveTab({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ParentController>();

    return Obx(() {
      final panel = controller.incentivePanel.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SegmentedButton<IncentivePanel>(
              segments: const [
                ButtonSegment(
                  value: IncentivePanel.wishes,
                  icon: Icon(Icons.favorite_border, size: 16),
                  label: Text('心愿'),
                ),
                ButtonSegment(
                  value: IncentivePanel.points,
                  icon: Icon(Icons.stars_outlined, size: 16),
                  label: Text('积分'),
                ),
              ],
              selected: {panel},
              onSelectionChanged: (value) =>
                  controller.incentivePanel.value = value.first,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              panel == IncentivePanel.wishes
                  ? '孩子的心愿与兑换申请 · 余额随账本更新'
                  : '分值设置 · 奖励与扣分 · 积分记录',
              style: const TextStyle(
                fontSize: AppType.captionSize,
                color: AppColors.textMuted,
              ),
            ),
          ),
          Expanded(
            child: panel == IncentivePanel.wishes
                ? const WishesParentTab()
                : const PointsTab(),
          ),
        ],
      );
    });
  }
}
