import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../controllers/student_controller.dart';
import '../../../models/focus_session_model.dart';
import '../../../models/plan_archive.dart';
import '../../../models/study_plan_checkin_model.dart';
import '../../../models/study_plan_model.dart';
import '../../../models/workout_model.dart';
import '../../../widgets/daily_practice_block.dart';
import '../../../widgets/dictation_card.dart';
import '../../../widgets/reading_task_card.dart';
import '../../../widgets/read_aloud_card.dart';
import '../../../widgets/day_calendar.dart';
import '../../parent/plans_archive_page.dart';
import '../../shared/plan_history.dart';
import '../../shared/plan_history_view.dart';
import '../../shared/study_plan_execution.dart';
import '../focus_timer_launcher.dart';
import '../widgets/focus_quick_picker.dart';
import '../widgets/focus_summary_card.dart';
import '../widgets/focus_timer_entry.dart';
import '../../../design/tokens.dart';

class PlanTab extends StatefulWidget {
  /// [showWorkoutEntry] 只由「提升」tab 传 true：那一页直接铺开计划内容，
  /// 顶部补一条运动入口。从 `/boost-plan` 单独进计划页时不带这张卡 ——
  /// 运动入口只有提升页这一处，不复制第二份。
  const PlanTab({super.key, this.showWorkoutEntry = false});

  final bool showWorkoutEntry;

  @override
  State<PlanTab> createState() => _PlanTabState();
}

class _PlanTabState extends State<PlanTab> {
  /// 日历上选中的那一天。
  ///
  /// ⚠️ 是**实例字段**，不是 `static`。
  /// 作业页原来的那份是 `static final Rx<DateTime>` —— 那是**跨实例共享的全局状态**，
  /// 一个页面改了选中日期，另一个页面（以及测试里的另一个用例）看得见。
  /// 抽公共控件时顺手改成实例持有（见 `doc/historical-data-plan.md` §1.1 与 §2.5 第 2 条）。
  DateTime _selectedDate = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<StudentController>();

    return Obx(() {
      // 🔴 只展示还会推进的计划（待学生确认 + 已生效）。已完成 / 拒绝 / 撤回
      // 一律收进「历史计划」入口 —— 口径取自 plan_archive.dart，不在这里
      // 另写一遍 status 判断（漏一个状态就会「卡还在、计数里却没有」）。
      final workouts = activeWorkoutPlans(controller.workoutPlans);
      final plans = activeStudyPlans(controller.studyPlans)
        ..sort((a, b) {
          const pendingOrder = {StudyPlanStatus.pendingStudentConfirm: 0};
          return (pendingOrder[a.status] ?? 1).compareTo(
            pendingOrder[b.status] ?? 1,
          );
        });
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            '计划',
            style: TextStyle(fontSize: AppType.headlineSize, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          _TodayCheckinBanner(controller: controller),
          const SizedBox(height: 12),
          FocusSummaryCard(controller: controller),
          const SizedBox(height: 12),
          _FreeFocusButton(controller: controller),
          const SizedBox(height: 18),
          // ===== 今日打卡 =====
          //
          // 这一区装的是**每天都要做一遍、每次几分钟**的东西。2026-11-12 起
          // 原本散在「复习」页的两块日常入口（概念训练 / 单词打卡）也并到这里：
          // 复习页只回答「做错的题怎么复习」，日常打卡回答「今天要做什么」。
          //
          // 再往下一层：三件小练（每日概念打卡 / 今日概念训练 / 英语单词打卡）
          // 收进**同一张大卡**里逐行列出 —— 它们本来就是同一类东西，
          // 各占一张卡时孩子要读三遍才知道今天有哪几件小事。
          // 家长刚出的题直接挂在「每日概念打卡」下面，不用先进打卡页才看得见。
          const DailyPracticeBlock(),
          const SizedBox(height: 12),
          // 朗读打卡：英语 / 语文。与英文阅读任务是两件事 ——
          // 阅读是"布置一本书读到第几课"，朗读是"读一段并录音计时得积分"。
          const ReadAloudCard(),
          const SizedBox(height: 12),
          // 听写：语文选课文 / 英语选单元区间，服务端语音逐词报，出清单自己对答案。
          const DictationCard(),
          const SizedBox(height: 12),
          // 英文阅读任务。与上面那张卡是两件事：小练按天出题、做完就没了；
          // 阅读是**一本书的长期任务**，没读就顺延到明天，一直挂到整本读完。
          // 合成一块会让「今天还剩几件事」这个数字一半按天算、一半按书算。
          const ReadingTaskCard(),
          const SizedBox(height: 18),
          // ===== 学习计划（页底：只放有效计划，已结束的走「历史计划」） =====
          _sectionHeader('学习计划', controller),
          if (plans.isEmpty)
            _emptyPlanCard()
          else ...[
            // 计划页的「某一天」= **那天该做哪些计划 + 打了没有**，
            // 不是「那天创建了哪些计划」—— 计划本身是跨时间的规则（方案 §2.3）。
            WeekStrip(
              selectedDate: _selectedDate,
              today: DateTime.now(),
              onDateSelected: (d) => setState(() => _selectedDate = d),
              marks: _marksForSelectedDate(controller),
            ),
            const SizedBox(height: 12),
            PlanHistorySection(
              day: _historyForSelectedDate(controller),
            ),
            const SizedBox(height: 12),
            ...plans.map(
              (plan) => Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(
                    color: plan.status == StudyPlanStatus.pendingStudentConfirm
                        ? AppColors.warning
                        : AppColors.border,
                    width: plan.status == StudyPlanStatus.pendingStudentConfirm
                        ? 1.5
                        : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            plan.title,
                            style: const TextStyle(
                              fontSize: AppType.titleSize,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _statusColor(plan.status)
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            _statusLabel(plan.status),
                            style: TextStyle(
                              color: _statusColor(plan.status),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(plan.content),
                    Text('类型：${plan.type}'),
                    Text(
                      '时间：${plan.startAt.toLocal().toString().substring(0, 10)} - ${plan.endAt.toLocal().toString().substring(0, 10)}',
                    ),
                    Text('执行周期：${plan.cycleType.label}'),
                    if (plan.cycleType == WorkoutCycleType.weekly)
                      Text('执行日：${plan.customWeekdays.join(', ')}'),
                    const SizedBox(height: 12),
                    if (plan.status == StudyPlanStatus.pendingStudentConfirm)
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () => controller.updateStudyPlanStatus(
                                plan.id,
                                StudyPlanStatus.active,
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.success,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('接受'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () =>
                                  _showRejectDialog(context, controller, plan),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.dangerText,
                                side: const BorderSide(color: AppColors.danger),
                              ),
                              child: const Text('拒绝'),
                            ),
                          ),
                        ],
                      )
                    else if (plan.status == StudyPlanStatus.active) ...[
                      // 计划里最常见的是「每天阅读 20 分钟」这类事 ——
                      // 它和作业一样，需要一个「到底花了多久」的答案。
                      FocusTimerEntry(
                        targetId: plan.id,
                        hasRecordedTime:
                            controller.todaySecondsForPlan(plan.id) > 0,
                        onTap: () => FocusTimerLauncher.open(
                          context,
                          controller,
                          FocusTarget.plan(
                            plan,
                            recordedSeconds:
                                controller.todaySecondsForPlan(plan.id),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      PlanExecutionSection(
                        plan: plan,
                        checkinKeys: controller.checkinDateKeys(plan.id),
                        interactive: true,
                          checkedToday: controller.isCheckedInToday(plan.id),
                          onToggleToday: () =>
                              controller.toggleTodayCheckin(plan),
                        ),
                    ]
                    else if (plan.status == StudyPlanStatus.rejected) ...[
                      const Text(
                        '已拒绝，等待家长调整',
                        style: TextStyle(color: AppColors.dangerText),
                      ),
                      if (plan.rejectReason.isNotEmpty)
                        Text(
                          '拒绝理由：${plan.rejectReason}',
                          style: const TextStyle(color: AppColors.dangerText),
                        ),
                    ] else
                      const Text(
                        '已完成',
                        style: TextStyle(color: AppColors.primaryText),
                      ),
                  ],
                ),
              ),
            ),
          ],
          // ===== 运动计划（与学习计划并列） =====
          //
          // 运动和学习是两类并列的计划：标题行长得一样（左标题 + 右历史计划），
          // 主列表也只放还会执行的（isActive）——「已结束」由 plan_archive.dart
          // 一处判定，这里不再写第二遍。空态与学习计划同一句话。
          if (widget.showWorkoutEntry) ...[
            const SizedBox(height: 18),
            _sectionHeader('运动计划', controller),
            if (workouts.isEmpty)
              _emptyPlanCard()
            else
              ...workouts.map(
                (plan) => _workoutCard(controller, plan),
              ),
            // 打卡表单、日历和历史记录都在专用运动页，这里只留一条入口，
            // 不能因为主列表改成并列卡片就把「记一次运动」的路弄丢。
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => Get.toNamed('/boost-workout'),
                icon: const Icon(Icons.fitness_center, size: 16),
                label: const Text('运动打卡 / 新增计划'),
              ),
            ),
          ],
        ],
      );
    });
  }

  /// 选中那天该执行的计划（按**当前**规则回放 —— 见 `plan_history.dart`）。
  ///
  /// 只看 `active` 的计划：待确认 / 已拒绝 / 已撤回 / 已完成的计划
  /// **在当时也没有在执行**，把它们算进历史会凭空多出「欠着的活」。
  List<StudyPlanModel> _activePlans(StudentController controller) => controller
      .studyPlans
      .where((p) => p.status == StudyPlanStatus.active)
      .toList();

  Map<String, Set<String>> _checkinsByPlan(StudentController controller) {
    final plans = _activePlans(controller);
    return {
      for (final p in plans) p.id: controller.checkinDateKeys(p.id),
    };
  }

  PlanHistoryDay _historyForSelectedDate(StudentController controller) =>
      replayPlanHistory(
        plans: _activePlans(controller),
        date: _selectedDate,
        checkinKeysByPlan: _checkinsByPlan(controller),
      );

  /// 周历上的打点：这一周里哪些天有该做的计划。
  ///
  /// 用 `DayMarks`（通用日历的入参）而不是计划自己的类型 ——
  /// 日历不认识「学习计划」，它只认「这天有什么」。同一天可能既有该做的
  /// 又有打卡，所以两类都填：`homework` 槽放「该做几项」、`checkin` 槽放
  /// 「打了几项」。这样**打点数量本身就编码了「欠着」**（该做的比打的多）。
  Map<String, DayMarks> _marksForSelectedDate(StudentController controller) {
    final plans = _activePlans(controller);
    if (plans.isEmpty) return const {};

    // 只算选中日所在的那一周（周历只显示 7 格）。
    final monday = _selectedDate.subtract(
      Duration(days: _selectedDate.weekday - 1),
    );
    final byPlan = _checkinsByPlan(controller);

    final result = <String, DayMarks>{};
    for (var i = 0; i < 7; i++) {
      final day = DateTime(monday.year, monday.month, monday.day + i);
      final replayed = replayPlanHistory(
        plans: plans,
        date: day,
        checkinKeysByPlan: byPlan,
      );
      if (replayed.scheduledCount == 0 && replayed.checkedCount == 0) continue;
      result[studyPlanDateKey(day)] = DayMarks(
        homework: replayed.scheduledCount,
        checkin: replayed.checkedCount,
      );
    }
    return result;
  }

  /// 拒绝计划弹窗：可选填写拒绝理由
  void _showRejectDialog(
    BuildContext context,
    StudentController controller,
    StudyPlanModel plan,
  ) {
    final reasonCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('拒绝学习计划'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('计划：${plan.title}'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              maxLines: 3,
              maxLength: 100,
              decoration: const InputDecoration(
                hintText: '说说你的理由（选填），让家长更好地调整计划',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final reason = reasonCtrl.text.trim();
              Navigator.pop(dialogContext);
              controller.rejectStudyPlan(plan.id, reason: reason);
            },
            child: const Text('确认拒绝'),
          ),
        ],
      ),
    );
  }

  /// 两类计划共用的标题行：左边标题，右边并排「历史计划」入口。
  ///
  /// 虫子原话：运动计划和学习计划并列，要长得一样。所以标题行只写一份，
  /// 两边各传自己的名字；归档页也不复制第二份，只把学生控制器交给共用的
  /// PlansArchivePage，「哪些算已结束」仍只有 plan_archive.dart 一处。
  Widget _sectionHeader(String title, StudentController controller) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: AppType.titleSize, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            _archiveLink(
              '历史计划',
              () => PlansArchivePage.open(context, student: controller),
            ),
          ],
        ),
      );

  /// 两类计划共用的空态：同一句话、同一张卡（用户明确要求「一样」）。
  Widget _emptyPlanCard() => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: const Text('今天没有需要执行的计划'),
      );

  /// 提升页里的运动计划卡：只展示还会执行的计划，打卡仍去专用运动页
  /// （那里有表单 / 日历 / 记录，主列表不复制第二套打卡规则）。
  Widget _workoutCard(StudentController controller, WorkoutPlan plan) {
    final checkedIn = controller.isWorkoutPlanCheckedIn(
      plan.id,
      DateTime.now(),
    );
    final record = controller.workoutRecordForPlan(plan.id, DateTime.now());

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  plan.title,
                  style: const TextStyle(
                    fontSize: AppType.titleSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: (checkedIn ? AppColors.success : AppColors.warning)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  checkedIn ? '已打卡' : '待打卡',
                  style: TextStyle(
                    color: checkedIn ? AppColors.success : AppColors.warning,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('项目：${plan.project}'),
          Text('时间段：${plan.startTime} ~ ${plan.endTime}'),
          Text('目标时长：${plan.targetMinutes} 分钟'),
          Text('周期：${plan.cycleType.label}'),
          if (plan.cycleType == WorkoutCycleType.weekly &&
              plan.customWeekdays.isNotEmpty)
            Text('执行日：${plan.customWeekdays.join(', ')}'),
          if (checkedIn && record != null)
            Text('今天已记 ${record.minutes} 分钟'),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: () => Get.toNamed('/boost-workout'),
              icon: const Icon(Icons.fitness_center, size: 16),
              label: Text(checkedIn ? '修改打卡' : '去打卡'),
            ),
          ),
        ],
      ),
    );
  }

  /// 历史入口小标签：与所属标题同一行，点进去看已结束的计划。
  Widget _archiveLink(String label, VoidCallback onTap) => Material(
        // 自带透明 Material：PlanTab 是纯 ListView，单独渲染它的测试没有
        // Scaffold 祖先，裸 InkWell 会抛「No Material widget found」。
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.history, size: 14, color: AppColors.textMuted),
                const SizedBox(width: 3),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: AppType.labelSize,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Color _statusColor(StudyPlanStatus status) {
    switch (status) {
      case StudyPlanStatus.pendingStudentConfirm:
        return AppColors.warning;
      case StudyPlanStatus.active:
        return AppColors.success;
      case StudyPlanStatus.rejected:
        return AppColors.danger;
      case StudyPlanStatus.withdrawn:
        return AppColors.textMuted;
      case StudyPlanStatus.completed:
        return AppColors.primary;
    }
  }

  String _statusLabel(StudyPlanStatus status) {
    switch (status) {
      case StudyPlanStatus.pendingStudentConfirm:
        return '待确认';
      case StudyPlanStatus.active:
        return '已生效';
      case StudyPlanStatus.rejected:
        return '已拒绝';
      case StudyPlanStatus.withdrawn:
        return '已撤回';
      case StudyPlanStatus.completed:
        return '已完成';
    }
  }
}

/// 今日学习计划打卡提示卡
class _TodayCheckinBanner extends StatelessWidget {
  const _TodayCheckinBanner({required this.controller});

  final StudentController controller;

  @override
  Widget build(BuildContext context) {
    final todays = controller.todayPlans;
    // 空态不画方框：下面「学习计划」区已经如实写了「今天没有需要执行的计划」，
    // 页顶再摆一个空框只会把首屏变成两块空白（虫子 2026-12-14 明确要求）。
    if (todays.isEmpty) return const SizedBox.shrink();

    final pending = controller.todayPendingCheckinCount;
    final allDone = pending == 0;
    final color = allDone ? AppColors.success : AppColors.warning;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                allDone ? Icons.verified : Icons.notifications_active,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  allDone ? '今天的学习计划已全部打卡，继续保持！' : '今天有 $pending 个学习计划待打卡',
                  style: TextStyle(
                    color: color,
                    fontSize: AppType.bodySize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            todays.map((p) => p.title).join('、'),
            style: const TextStyle(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

/// 「临时打卡」：选个标签就开闹钟。
///
/// 放在计划页顶部而不是作业页：这里是「我今天要做点什么」的地方，
/// 而临时打卡本质上是一个**没写进计划的计划**。
class _FreeFocusButton extends StatelessWidget {
  const _FreeFocusButton({required this.controller});

  final StudentController controller;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () async {
          final label = await showFocusQuickPicker(context);
          if (label == null || !context.mounted) return;
          await FocusTimerLauncher.open(
            context,
            controller,
            FocusTarget.free(label),
          );
        },
        icon: const Icon(Icons.alarm_add_rounded),
        label: const Text('临时打卡 · 记一段时间'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primaryText,
          side: const BorderSide(color: AppColors.primary),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }
}
