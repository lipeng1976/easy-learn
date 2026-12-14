import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../controllers/classroom_controller.dart';
import '../../controllers/student_controller.dart';
import '../../models/classroom_model.dart';
import '../../models/homework_model.dart';
import '../../services/http_classroom_repository.dart';
import '../../widgets/roster_table.dart';
import '../../design/tokens.dart';

/// 学生端「班级」tab。
///
/// 三件事：看公告与花名册 → 从当天作业里挑一份发布 → 接收同学发的作业
/// （在自己作业下新建一项）或忽略（只把待办清掉）。
///
/// 「申请加入班级」在「伴学结伴」页（2026-12-03 从个人信息搬过去）——
/// 它是偶发动作，不占这里的常驻位置；空态只给一个跳转按钮。
/// 没有本地降级：班级的本质是"另一个人的作业"，纯本地库里没有第二个人。
class ClassroomTab extends StatefulWidget {
  const ClassroomTab({super.key});

  @override
  State<ClassroomTab> createState() => _ClassroomTabState();
}

class _ClassroomTabState extends State<ClassroomTab> {
  late final ClassroomController controller;
  String? _classroomId;

  @override
  void initState() {
    super.initState();
    controller = Get.put(ClassroomController());
    // 默认选中第一个班：公告原本要「先点班级卡片」才出现，
    // 学生打开 tab 只看到班级列表，以为没有查看公告的地方。
    controller.loadFor('student').then((_) {
      if (!mounted || controller.classrooms.isEmpty) return;
      _openClass(controller.classrooms.first.id);
    });
  }

  Future<void> _openClass(String classroomId) async {
    setState(() => _classroomId = classroomId);
    await Future.wait([
      controller.loadAnnouncements(classroomId),
      controller.loadMembers(classroomId),
    ]);
  }

  List<HomeworkItem> get _todayHomework {
    if (!Get.isRegistered<StudentController>()) return const [];
    final now = DateTime.now();
    return Get.find<StudentController>().homeworkList.where((item) {
      final day = item.dueAt;
      return day.year == now.year &&
          day.month == now.month &&
          day.day == now.day;
    }).toList();
  }

  /// 发布入口只列**当天**的作业。别的日子的作业不出现在这里。
  ///
  /// 默认全选（用户口径：「默认要全选上，再发送」）；可以取消勾选再发。
  /// 🔴 已经发过的项不能默认勾上：服务端一份作业只能发一次，勾了也会被跳过，
  ///    界面却像"全选都发了"，同学那边一份都收不到（2026-12-03 实际踩到）。
  Future<void> _chooseHomeworkToPublish() async {
    final candidates = _todayHomework;
    if (candidates.isEmpty) {
      Get.snackbar('发布到班级', '今天还没有作业项，先录入一份再发布');
      return;
    }
    // 发件箱一条分享可能带多份，必须读 homeworkItems；
    // 只看 share.homeworkId 会漏掉批里的第二份以后，照样重复发。
    final publishedIds = <String>{
      for (final share in controller.sent)
        for (final hw in share.homeworkItems) hw.homeworkId,
    };
    final publishable = candidates
        .where((x) => !publishedIds.contains(x.id))
        .toList();
    if (publishable.isEmpty) {
      Get.snackbar('发布到班级', '今天的作业都发过了，不用重复发送');
      return;
    }
    final selected = <String>{for (final item in publishable) item.id};
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '选择今天要发布的作业',
                          style: TextStyle(
                            fontSize: AppType.bodySize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setSheetState(() {
                          if (selected.length == publishable.length) {
                            selected.clear();
                          } else {
                            selected.addAll(publishable.map((x) => x.id));
                          }
                        }),
                        child: Text(
                          selected.length == publishable.length ? '取消全选' : '全选',
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in candidates)
                        CheckboxListTile(
                          value: selected.contains(item.id),
                          title: Text(
                            item.title.isEmpty ? '未命名作业' : item.title,
                          ),
                          subtitle: Text(
                            publishedIds.contains(item.id)
                                ? '已发布过，不用再发'
                                : (item.subject.isEmpty ? '未分科' : item.subject),
                          ),
                          onChanged: publishedIds.contains(item.id)
                              ? null
                              : (checked) => setSheetState(() {
                                  if (checked == true) {
                                    selected.add(item.id);
                                  } else {
                                    selected.remove(item.id);
                                  }
                                }),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () => Navigator.pop(context, true),
                      child: Text('发送（${selected.length} 项）'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != true || _classroomId == null) return;
    // 按当天列表顺序，不按 Set 的迭代顺序 —— 后者不保证，
    // 接受方的作业项顺序会跟着飘，看着像"少了一项"。
    final ids = publishable
        .where((x) => selected.contains(x.id))
        .map((x) => x.id)
        .toList();
    await controller.publish(classroomId: _classroomId!, homeworkIds: ids);
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (controller.busy.value && controller.classrooms.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }
      return RefreshIndicator(
        onRefresh: () async {
          await controller.loadFor('student');
          final id = _classroomId;
          if (id != null) await _openClass(id);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            if (controller.message.value.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  controller.message.value,
                  style: const TextStyle(color: AppColors.textMuted),
                ),
              ),
            const _SectionTitle('我的班级'),
            if (controller.classrooms.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      const Text(
                        '还没有加入班级。到「伴学结伴 → 加入班级」输入老师给的班级号。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                      const SizedBox(height: 8),
                      // 这里只放一个跳转，不放输入框：班级页是「看班级」的地方，
                      // 入班是偶发动作，真正要填号的位置在「伴学结伴」。
                      TextButton.icon(
                        onPressed: () => Get.toNamed('/binding'),
                        icon: const Icon(Icons.group_add_outlined, size: 18),
                        label: const Text('去伴学结伴加入'),
                      ),
                    ],
                  ),
                ),
              )
            else
              for (final room in controller.classrooms)
                Card(
                  color: room.id == _classroomId
                      ? AppColors.background
                      : AppColors.card,
                  child: ListTile(
                    title: Text(room.name),
                    subtitle: Text(
                      '班级号 ${room.code} · ${room.memberCount} 名同学',
                    ),
                    onTap: () => _openClass(room.id),
                  ),
                ),
            if (_classroomId != null) ...[
              const SizedBox(height: 4),
              _AnnouncementBox(
                notices: controller.announcements,
                onDetails: () => _showAllAnnouncements(context),
              ),
              const SizedBox(height: 12),
              _RosterBox(members: controller.members),
            ],
            // 「当日作业」一个方框里放两件事：接受别人发的、发布自己录入的。
            _AccentBox(
              color: AppColors.primary,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.assignment_outlined,
                        color: AppColors.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          '当日作业',
                          style: TextStyle(
                            color: AppColors.primaryText,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: controller.busy.value
                            ? null
                            : _chooseHomeworkToPublish,
                        icon: const Icon(Icons.send, size: 16),
                        label: const Text('发布我的作业'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (controller.inbox.isEmpty)
                    const Text(
                      '还没有收到同学发布的作业',
                      style: TextStyle(color: AppColors.textMuted),
                    )
                  else
                    for (final item in controller.inbox)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                // 单项也要带科目：只看标题分不清是哪门功课（2026-12-03）。
                                item.homeworkItems.length == 1
                                    ? item.homeworkItems.first.inboxLabel
                                    : '班级作业（${item.homeworkItems.length} 项）',
                                style: const TextStyle(
                                  fontSize: AppType.bodySize,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${item.share.senderName} 发布 · ${item.subjectLabel}'
                                '${item.homeworkItems.length > 1 ? ' · 共 ${item.homeworkItems.length} 项' : ''}',
                                style: const TextStyle(
                                  color: AppColors.textMuted,
                                ),
                              ),
                              if (item.homeworkItems.length > 1) ...[
                                const SizedBox(height: 6),
                                for (final hw in item.homeworkItems)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8, top: 2),
                                    child: Text(
                                      // 每一项「科目：作业内容」，科目永远在最前面。
                                      '· ${hw.inboxLabel}',
                                      style: const TextStyle(fontSize: AppType.bodySize),
                                    ),
                                  ),
                              ] else if (item.share.summary.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(item.share.summary),
                              ],
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed: controller.busy.value
                                        ? null
                                        : () => controller.respond(
                                            item.receiptId,
                                            ClassInboxAction.ignored,
                                          ),
                                    child: const Text('忽略'),
                                  ),
                                  const SizedBox(width: 8),
                                  ElevatedButton(
                                    onPressed: controller.busy.value
                                        ? null
                                        : () => controller.respond(
                                            item.receiptId,
                                            ClassInboxAction.accepted,
                                          ),
                                    child: Text(
                                      item.homeworkItems.length > 1
                                          ? '全部接受'
                                          : '接受',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
            const _SectionTitle('我发布过的'),
            if (controller.sent.isEmpty)
              const Card(child: ListTile(title: Text('还没有发布过')))
            else
              for (final share in controller.sent)
                Card(
                  child: ListTile(
                    title: Text(share.title),
                    subtitle: Text(
                      '${share.classroomName} · ${share.senderName}',
                    ),
                  ),
                ),
          ],
        ),
      );
    });
  }

  /// 公告只列最后一条有效项（服务端按时间倒序），点「详情」才展开。
  ///
  /// 详情里分「当前 / 历史」两页：历史 = **已过期**的那些，它们在班级公共区
  /// 已经不显示了，但孩子想问「老师上周说过什么」时还得翻得到。
  void _showAllAnnouncements(BuildContext context) {
    var showHistory = false;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          final notices = showHistory
              ? controller.announcementHistory
              : controller.announcements;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.75,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                    child: Row(
                      children: [
                        const Text(
                          '班级公告',
                          style: TextStyle(
                            fontSize: AppType.titleSize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        _NoticeScopeTab(
                          label: '当前',
                          selected: !showHistory,
                          onTap: () => setSheetState(() => showHistory = false),
                        ),
                        const SizedBox(width: 6),
                        _NoticeScopeTab(
                          label: '历史',
                          selected: showHistory,
                          onTap: () => setSheetState(() => showHistory = true),
                        ),
                      ],
                    ),
                  ),
                  if (notices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        showHistory ? '没有已过期的公告' : '还没有公告',
                        style: const TextStyle(color: AppColors.textMuted),
                      ),
                    )
                  else
                    Expanded(
                      child: ListView(
                        children: [
                          for (final notice in notices)
                            ListTile(
                              title: Text(notice.content),
                              subtitle: Text(
                                '${notice.authorName} · ${notice.createdAt?.toLocal().toString().substring(0, 16) ?? ''}'
                                '${notice.expired ? ' · 已过期' : ''}',
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 「当前 / 历史」小切换：只在这张底部弹窗里用，比 ChoiceChip 更紧凑。
class _NoticeScopeTab extends StatelessWidget {
  const _NoticeScopeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? AppColors.warning : Colors.white,
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
            color: selected
                ? AppColors.warning
                : AppColors.textMuted.withValues(alpha: 0.35),
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : AppColors.textMuted,
            fontSize: AppType.labelSize,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );
}

/// 计划页那种「浅色底 + 同色半透明边框」的提示框。
/// 公告与待接收作业共用同一套视觉语言，颜色区分语义。
class _AccentBox extends StatelessWidget {
  const _AccentBox({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      border: Border.all(color: color.withValues(alpha: 0.5), width: 1.2),
    ),
    child: child,
  );
}

class _AnnouncementBox extends StatelessWidget {
  const _AnnouncementBox({required this.notices, required this.onDetails});

  final List<ClassAnnouncementModel> notices;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    const color = AppColors.warning;
    final latest = notices.isEmpty ? null : notices.first;
    return _AccentBox(
      color: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.campaign_outlined, color: color, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '班级公告',
                  style: TextStyle(color: color, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(onPressed: onDetails, child: const Text('详情')),
            ],
          ),
          if (latest == null)
            const Text(
              '老师还没有发布公告',
              style: TextStyle(color: AppColors.textMuted),
            )
          else ...[
            const SizedBox(height: 4),
            Text(latest.content),
            const SizedBox(height: 4),
            Text(
              '${latest.authorName} · ${latest.createdAt?.toLocal().toString().substring(0, 16) ?? ''}'
              // 有效期必须写出来：孩子看到「周三前交」得知道这条什么时候作废，
              // 否则第二天找不到会以为被老师删了。
              '${latest.expiresAt == null ? '' : ' · 有效至 ${latest.expiresAt!.toLocal().toString().substring(0, 16)}'}'
              '${notices.length > 1 ? ' · 另有 ${notices.length - 1} 条' : ''}',
              style: const TextStyle(fontSize: AppType.labelSize, color: AppColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _RosterBox extends StatelessWidget {
  const _RosterBox({required this.members});

  final List<ClassroomMemberModel> members;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text('班级花名册', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        if (members.isEmpty)
          const ListTile(
            title: Text(
              '还没有同学加入',
              style: TextStyle(color: AppColors.textMuted),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: RosterTable(members: members),
          ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: AppType.titleSize, fontWeight: FontWeight.w700),
    ),
  );
}
