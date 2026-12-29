import 'dart:developer' as developer;

import 'package:get/get.dart';

import 'domain/event_bus.dart';
import 'domain/events.dart';

/// §9.1 / §9.6 业务侧的**发布入口**（带守卫的薄封装）。
///
/// 为什么要有这一层，而不是业务控制器直接 `Get.find<PetEventBus>()`：
///
/// 1. **宠物模块不是启动时就注册**（`ensurePetModules` 的幂等守卫）：
///    由学生首页初始化 / 个人信息页在登录、身份有值之后才注册。
///    直接 `Get.find` 会在「还没走到注册点就交卷」时抛 not found ——
///    而交卷路径是业务核心，不该因为宠物没上线就失败。
/// 2. **发布失败绝不能影响业务**。每个函数自带 try/catch + developer.log，
///    与 [PetEventBus.publish] 的逐订阅者隔离叠加成双保险：
///    业务模块连「宠物模块炸了」这件事都感知不到。
///
/// 未注册时静默返回（不是错误 —— 只是还没人听）。
/// 守卫判据用 `Get.isRegistered<PetEventBus>()` 而不是 PetController：
/// 总线是宠物模块最先注册的那一环，业务只需要关心「有没有人在听」。
void publishCheckInEvent({
  required int streakDays,
  bool allCorrect = false,
  String? quizId,
  int wrongCount = 0,
}) {
  _publish(CheckIn(
    streakDays: streakDays,
    allCorrect: allCorrect,
    quizId: quizId,
    wrongCount: wrongCount,
  ));
}

/// 朗读打卡完成（不看对错，一律鼓励）。
void publishReadAloudCheckInEvent({required String logId}) {
  _publish(ReadAloudCheckIn(logId: logId));
}

void publishStudyCompleted({
  required int minutes,
  required int pointsEarned,
  String? topic,
  String? paperId,
}) {
  _publish(StudyCompleted(
    minutes: minutes,
    pointsEarned: pointsEarned,
    topic: topic,
    paperId: paperId,
  ));
}

void publishWrongAnswer(String wrongType) {
  _publish(WrongAnswer(wrongType: wrongType));
}

void publishStreakChanged({required int streakDays, bool broken = false}) {
  _publish(StreakChanged(streakDays: streakDays, broken: broken));
}

void _publish(PetReadOnlyEvent event) {
  if (!Get.isRegistered<PetEventBus>()) return;
  try {
    Get.find<PetEventBus>().publish(event);
  } catch (e, st) {
    // 双保险里的第二层：总线自己的逐订阅者 try/catch 之外的最后兜底。
    developer.log('PetReadOnlyEvent publish failed: $e',
        error: e, stackTrace: st);
  }
}
