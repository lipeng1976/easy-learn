import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../domain/pet_controller.dart';
import '../domain/points_ledger.dart';
import '../theme/pet_theme.dart';

/// 积分兑鱼干卡（§8.0：只进不退、按积分封顶）。
///
/// 2026-12-25 从 [PetEntryCards] 抽出为独立组件：萌宠中心页
/// （`/pet-center`）与原个人信息页都要这一张卡 —— 兑换规则
/// （1:N、每日额度、粒度）只许有一份实现，两处共用。
///
/// 未领养时整卡隐藏：鱼干先有猫才有用。学生端守卫由调用方承担
/// （原 `profile_page.dart` 的 `if (isStudent && user != null)` 块、
/// 萌宠中心页本身只对学生端「我的」tab 开放）。
class PetExchangeCard extends StatelessWidget {
  const PetExchangeCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!Get.find<PetController>().petAdopted.value) {
        return const SizedBox.shrink();
      }
      final l = Get.find<PointsLedger>();
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: PetTheme.warmCard(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.swap_horiz_rounded,
                    color: PetTheme.accent, size: 20),
                const SizedBox(width: 8),
                const Text('积分兑鱼干',
                    style: TextStyle(
                        fontSize: PetType.heading,
                        fontWeight: FontWeight.w700,
                        color: PetTheme.textMain)),
                const Spacer(),
                Obx(() => Text(
                    '已兑 ${l.usedToday}/${l.config.dailyExchangeLimit} 积分',
                    style: const TextStyle(
                        fontSize: PetType.caption, color: PetTheme.textSub))),
              ],
            ),
            const SizedBox(height: 8),
            Obx(() => Text('1 积分 = ${l.config.exchangeRate} 鱼干 · 只进不退',
                style: const TextStyle(
                    fontSize: PetType.caption, color: PetTheme.textSub))),
            const SizedBox(height: 10),
            Row(
              children: [
                _quickExchange(l, 10),
                const SizedBox(width: 8),
                _quickExchange(l, 50),
                const SizedBox(width: 8),
                _quickExchange(l, 100),
              ],
            ),
            Obx(() {
              final quotaLeft = l.remainingDailyQuota;
              if (quotaLeft >= l.config.exchangeStep &&
                  l.points.value >= l.config.exchangeStep) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  quotaLeft < l.config.exchangeStep
                      ? '今天已经换满 ${l.config.dailyExchangeLimit} 积分啦，明天再来换～'
                      : '积分不够啦，再复习两天吧',
                  style: const TextStyle(
                      fontSize: PetType.caption, color: PetTheme.textSub),
                ),
              );
            }),
          ],
        ),
      );
    });
  }

  Widget _quickExchange(PointsLedger l, int amount) => Expanded(
        child: Obx(() {
          final gain = l.config.fishFor(amount);
          final disabled = l.usedToday + amount > l.config.dailyExchangeLimit ||
              l.points.value < amount;
          return SizedBox(
            height: PetTheme.minTapTarget,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                    color: disabled
                        ? PetTheme.disabled
                        : PetTheme.accent.withValues(alpha: 0.5)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(PetRadius.card)),
                foregroundColor: PetTheme.textMain,
                disabledForegroundColor: PetTheme.textSub,
              ),
              // 兑换是异步落库：成功后 toast 由 ledger 统一发出。
              onPressed: disabled ? null : () => l.exchangePoints(amount),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('$amount 积分',
                      style: const TextStyle(
                          fontSize: PetType.label, fontWeight: FontWeight.w700)),
                  Text('→ $gain 鱼干',
                      style: const TextStyle(
                          fontSize: PetType.tiny, color: PetTheme.textSub)),
                ],
              ),
            ),
          );
        }),
      );
}