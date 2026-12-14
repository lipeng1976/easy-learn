import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../constants/subject_colors.dart';
import '../../constants/teacher_tab.dart';
import '../../controllers/classroom_controller.dart';
import '../../models/classroom_model.dart';
import '../../models/subject_scope.dart';
import '../../services/http_classroom_repository.dart';
import '../../widgets/day_calendar.dart';
import '../../widgets/roster_table.dart';
import 'widgets/teacher_context_bar.dart';
import '../../design/tokens.dart';
export '../../widgets/roster_table.dart';

/// 科目分组：两级列表（分组 → 科目），每个科目前面是可勾选的 Checkbox。
///
/// 扁平化后必须与 [kSubjectNames] 逐字一致，否则新科目会出现在配置里
/// 却永远勾不到。判据盯这一点（`classroom_test.dart`）。
const List<({String label, List<String> subjects})> kTeacherSubjectGroups = [
  (label: '主科', subjects: <String>['语文', '数学', '英语']),
  (label: '理科', subjects: <String>['物理', '化学', '生物']),
  (label: '文科', subjects: <String>['历史', '地理', '政治']),
  (label: '其他', subjects: <String>['其他']),
];

/// 家长端「计划」页的视觉基准（2026-12-02 老师指定）：
/// 页底 #F3F5FD、分组面板 #F4F2FB、细分隔线 #D9D7E2，
/// 彩色卡四套底色/边框/文字色都从截图取样。
const _planPageBg = AppColors.teacherPageBg;
const _planPanelBg = AppColors.neutralSurface;
const _planPanelBorder = AppColors.neutralBorder;

/// 浅色线条框（科目筛选区/单科块）：比面板边更淡一档，白底上只留一道细线。
const _planSubjBorder = AppColors.teacherSubjBorder;
const _planDivider = AppColors.teacherDivider;
const _planInk = AppColors.darkInk;
const _planMuted = AppColors.textMuted;
const _planBlue = AppColors.linkBlue;
const _planRed = AppColors.teacherRed;
const _planGreen = AppColors.teacherGreen;
const _planTan = AppColors.teacherTan;

const _planCardBlueBg = AppColors.teacherCardBlueBg;
const _planCardBlueBorder = AppColors.teacherCardBlueBorder;
const _planCardRedBg = AppColors.teacherCardRedBg;
const _planCardRedBorder = AppColors.teacherCardRedBorder;
const _planCardGreenBg = AppColors.teacherCardGreenBg;
const _planCardGreenBorder = AppColors.teacherCardGreenBorder;
const _planCardTanBg = AppColors.teacherCardTanBg;
const _planCardTanBorder = AppColors.teacherCardTanBorder;

/// 学科色只有一份：直接复用全局 kSubjectColors。
/// 2026-12-14 虫子纠正 —— 12-02 那套截图取样色只是样例，不是第二套真值。
const _subjectSwatches = kSubjectColors;

/// 班级行色块不按科目，仍从同一份学科色里取，不自造第六种蓝。
const _classRowSwatches = <Color>[
  AppPalette.subjectMath,
  AppPalette.subjectEnglish,
  AppPalette.subjectHistory,
  AppPalette.subjectPhysics,
  AppPalette.subjectChemistry,
  AppPalette.subjectChinese,
];

Color _swatchFor(String subject) => _subjectSwatches[subject] ?? _planMuted;

/// 老师首页：建班、管成员、按日期查作业完成情况。
/// 凭号加入其他班是低频动作，入口在个人信息设置里，不占这里的常驻位置。
///
/// 刻意不是家长首页的一个 tab —— 老师的 `visible_students` 为空，
/// 家长首页那一片（作业 / 错题 / 打卡 / 照片）对他全是空的。
/// 作业情况走服务端受控函数，只拿按班级/科目/日期剪过的结果。
class TeacherHomePage extends StatefulWidget {
  const TeacherHomePage({super.key});

  @override
  State<TeacherHomePage> createState() => _TeacherHomePageState();
}

class _TeacherHomePageState extends State<TeacherHomePage> {
  late final ClassroomController controller;
  TeacherTab _tab = TeacherTab.classroom;
  String? _selectedClassId;

  /// 作业检查的日期：与学生端同款周历 + 月历，**实例字段**（不是 static，
  /// 否则切班/切页会串日期）。服务端 `progress` 已支持 `date=YYYY-MM-DD`。
  DateTime _selectedDate = DateTime.now();

  /// 科目多选：空集 = 全部科目（不是"一科都不选"）。
  Set<String> _selectedSubjects = <String>{};

  /// 完成度过滤：全部 / 全部完成 / 有未完成。
  ClassProgressCompletion _completion = ClassProgressCompletion.all;

  final _noticeController = TextEditingController();

  /// 新公告的有效期（天）。默认 7 天 —— 绝大多数通知活不过一周，
  /// 而"忘了设期限"正是旧公告永远挂着的成因。
  int _noticeDays = 7;
  final _nameController = TextEditingController();
  final _schoolController = TextEditingController();
  final _classNoController = TextEditingController();

  /// 概况卡点击后滚到对应分组，不另开页面。
  final _pendingSectionKey = GlobalKey();
  final _teacherSectionKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // 页面测试会先注入带假仓库的控制器；生产环境没人注册，走正常创建。
    controller = Get.isRegistered<ClassroomController>()
        ? Get.find<ClassroomController>()
        : Get.put(ClassroomController());
    controller.loadFor('teacher').then((_) {
      if (!mounted) return;
      final id =
          _selectedClassId ??
          (controller.classrooms.isEmpty
              ? null
              : controller.classrooms.first.id);
      if (id != null) _openSelected(id);
    });
  }

  @override
  void dispose() {
    _noticeController.dispose();
    _nameController.dispose();
    _schoolController.dispose();
    _classNoController.dispose();
    super.dispose();
  }

  Future<void> _openSelected(String classroomId) async {
    setState(() => _selectedClassId = classroomId);
    await Future.wait([
      controller.loadMembers(classroomId),
      controller.loadTeachers(classroomId),
      controller.loadPendingStudents(classroomId),
      controller.loadProgress(classroomId, date: DayUtil.dayKey(_selectedDate)),
      controller.loadAnnouncements(classroomId),
    ]);
  }

  void _scrollTo(GlobalKey key) {
    final target = key.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
      alignment: 0.08,
    );
  }

  void _goToTab(TeacherTab tab, ClassroomModel room) {
    setState(() => _tab = tab);
    if (tab == TeacherTab.homework) {
      controller.loadProgress(room.id, date: DayUtil.dayKey(_selectedDate));
    } else if (tab == TeacherTab.roster) {
      controller.loadMembers(room.id);
    }
  }

  Future<void> _createClassroom() async {
    _nameController.clear();
    _schoolController.clear();
    _classNoController.clear();
    final created = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建班级'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '班级名称',
                hintText: '例如：四年级二班',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _schoolController,
              maxLength: 2,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: '学校简称',
                hintText: '2 个字母，如 CS',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _classNoController,
              maxLength: 6,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '班号',
                hintText: '6 位数字，如 240601',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '班级号 = 简称 + 班号，共 8 位。建班的人就是班主任。',
              style: TextStyle(fontSize: AppType.labelSize, color: AppColors.textMuted),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (created != true) return;
    final room = await controller.createClassroom(
      _nameController.text,
      schoolCode: _schoolController.text,
      classNo: _classNoController.text,
    );
    if (room != null && mounted) {
      await controller.loadFor('teacher');
      await _openSelected(room.id);
    }
  }

  /// 切换到指定日期后重新取数。日期是**服务端口径**：`date=YYYY-MM-DD`
  /// 按 Asia/Shanghai 的截止日筛，客户端不再按 dueAt 复筛一遍。
  Future<void> _pickDate(DateTime date) async {
    setState(() => _selectedDate = DayUtil.dayOnly(date));
    final id = _selectedClassId;
    if (id != null) {
      await controller.loadProgress(id, date: DayUtil.dayKey(_selectedDate));
    }
  }

  Future<void> _openMonthPicker() async {
    final picked = await MonthPickerLauncher.open(
      context,
      selectedDate: _selectedDate,
    );
    if (picked != null) await _pickDate(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _planPageBg,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        // 标题固定「老师端」，页面名交给正文里的大标题：
        // 跟「班级」页一致，也避免顶栏和正文标题各行写一遍。
        title: const Text('老师端'),
        actions: [
          // 老师端的帮助入口：没有它，老师视角的手册写了也打不开。
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: '使用帮助',
            onPressed: () => Get.toNamed('/help'),
          ),
          IconButton(
            icon: const Icon(Icons.person_outline),
            tooltip: '个人信息',
            onPressed: () => Get.toNamed('/profile'),
          ),
        ],
      ),
      // 建班是「班级管理」页的动作，别在检查/公告页也摆一个「+」。
      floatingActionButton: _tab == TeacherTab.classroom
          ? FloatingActionButton(
              backgroundColor: _planBlue,
              foregroundColor: Colors.white,
              onPressed: _createClassroom,
              child: const Icon(Icons.add),
            )
          : null,
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _tab.index,
        onTap: (index) async {
          final tab = TeacherTab.values[index];
          // 上一个菜单的操作结果（「已开启入班认证」之类）不该跟着贴到
          // 新菜单上；每次切菜单先清掉，页面只显示本页真正发生的事。
          controller.message.value = '';
          setState(() => _tab = tab);
          // 切到新菜单时按已选班级拉数据；没选过就取第一个班。
          // 不在 build 里拉：build 会重跑很多次，那样每个按钮都触发一次网络。
          if (tab != TeacherTab.classroom) {
            final id =
                _selectedClassId ??
                (controller.classrooms.isEmpty
                    ? null
                    : controller.classrooms.first.id);
            if (id == null) return;
            _selectedClassId = id;
            if (tab == TeacherTab.homework) {
              await controller.loadProgress(
                id,
                date: DayUtil.dayKey(_selectedDate),
              );
            }
            if (tab == TeacherTab.notice) await controller.loadAnnouncements(id);
            if (tab == TeacherTab.roster) await controller.loadMembers(id);
          }
        },
        type: BottomNavigationBarType.fixed,
        items: [
          for (final tab in TeacherTab.values)
            BottomNavigationBarItem(icon: Icon(tab.icon), label: tab.label),
        ],
      ),
      // 班级上下文是老师端的第二行「常驻」：切班一次，四页共用同一份选择。
      // 之前三页各画一份选择器，切了 A 页再进 B 页还是旧班 —— 那是静默串页。
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Obx(
            () => TeacherContextBar(
              classrooms: controller.classrooms.toList(),
              selectedId: _selectedClassId,
              onSelect: (id) => _openSelected(id),
            ),
          ),
          Expanded(child: _buildTab()),
        ],
      ),
    );
  }

  Widget _buildTab() {
    return switch (_tab) {
      TeacherTab.classroom => _buildClassPage(),
      TeacherTab.homework => _buildCheckPage(),
      TeacherTab.notice => _buildNoticePage(),
      TeacherTab.roster => _buildRosterPage(),
    };
  }

  // 班级选择已提升到 body 顶部的常驻 TeacherContextBar：四页共用一份选择，
  // 不再在检查 / 公告 / 花名册各画一份（那会让切班在页间串掉）。

  /// 还没有班级时的整页提示。三张菜单共用，别各自写一套灰字。
  Widget _noClassHint() => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.class_outlined, size: 36, color: _planMuted),
          SizedBox(height: 12),
          Text(
            '还没有班级，先到「班级」页建班',
            style: TextStyle(color: _planMuted, fontSize: AppType.bodySize),
          ),
        ],
      ),
    ),
  );

  Widget _buildClassPage() {
    return Obx(() {
      if (controller.busy.value && controller.classrooms.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }
      final rooms = controller.classrooms;
      final selectedRooms = _selectedClassId == null
          ? <ClassroomModel>[]
          : rooms.where((x) => x.id == _selectedClassId).toList();
      final selected = selectedRooms.isEmpty ? null : selectedRooms.first;
      // 真正加载失败才整页显示重试；开关成功提示不能把页面顶掉。
      if (rooms.isEmpty && controller.message.value.isNotEmpty) {
        return _ErrorHint(message: controller.message.value);
      }
      return RefreshIndicator(
        onRefresh: () async {
          await controller.loadFor('teacher');
          final id =
              _selectedClassId ??
              (controller.classrooms.isEmpty
                  ? null
                  : controller.classrooms.first.id);
          if (id != null) await _openSelected(id);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 96),
          children: [
            _PlanPageHeader(title: '班级', meta: '共 ${rooms.length} 个班'),
            const SizedBox(height: 20),
            if (controller.message.value.isNotEmpty) _planMessageBanner(),
            const _PlanSectionHeader(title: '我的班级', meta: '点一行查看详情'),
            const SizedBox(height: 10),
            _PlanPanel(
              children: [
                if (rooms.isEmpty)
                  _emptyPlanRow('还没有班级。点右下角「+」新建，创建后把班级号发给学生。')
                else
                  for (var i = 0; i < rooms.length; i++)
                    _PlanRow(
                      selected: rooms[i].id == _selectedClassId,
                      leading: _planSwatch(
                        _classRowSwatches[i % _classRowSwatches.length],
                      ),
                      title: rooms[i].name,
                      subtitle:
                          '班级号 ${rooms[i].code} · ${rooms[i].memberCount} 名学生',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            rooms[i].isHead ? '班主任' : '任课老师',
                            style: const TextStyle(
                              color: _planBlue,
                              fontSize: AppType.bodySize,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: _planBlue,
                          ),
                        ],
                      ),
                      onTap: () => _openSelected(rooms[i].id),
                    ),
              ],
            ),
            if (selected != null) ..._classDetail(selected),
          ],
        ),
      );
    });
  }

  /// 作业检查：跟学生端同款日历选日期 + 完成度过滤。
  ///
  /// 🔴 科目剪裁只在服务端做：班主任看全科目，任课老师只看到自己负责的科目。
  /// 客户端**不再替任课老师做二次科目过滤**（那会把班主任压成一科），
  /// 也**不给任课老师显示科目选择框**（服务端已经定好范围，给了只会误导）。
  /// 班主任那一档保留多选，但压成一行小 chip，把纵向空间让给完成情况。
  Widget _buildCheckPage() {
    return Obx(() {
      if (controller.classrooms.isEmpty && !controller.busy.value) {
        return _noClassHint();
      }
      final isHead = controller.progressIsHead.value;
      final groups = groupClassProgress(
        controller.progress,
        // 任课老师的数据已被服务端按科目剪过；这里再传科目只会误伤。
        subjects: isHead ? _selectedSubjects : const <String>{},
        completion: _completion,
      );
      final dayLabel = DayUtil.isSameDay(_selectedDate, DateTime.now())
          ? '今天'
          : '${_selectedDate.month}月${_selectedDate.day}日';
      final scopeLabel = isHead
          ? '班主任 · 全部科目'
          : (controller.progressSubject.value.isEmpty
                ? '任课老师'
                : '任课老师 · 仅${controller.progressSubject.value}');
      final total = controller.progress.length;
      final finished = controller.progress.where((x) => x.isFinished).length;
      return RefreshIndicator(
        onRefresh: () async {
          final id = _selectedClassId;
          if (id != null) {
            await controller.loadProgress(
              id,
              date: DayUtil.dayKey(_selectedDate),
            );
          }
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 96),
          children: [
            _PlanPageHeader(
              title: '作业检查',
              meta: total == 0
                  ? '$dayLabel · 暂无作业'
                  : '$dayLabel · $finished/$total 完成',
            ),
            const SizedBox(height: 20),
            WeekStrip(
              selectedDate: _selectedDate,
              today: DateTime.now(),
              onDateSelected: _pickDate,
              onPickMonth: _openMonthPicker,
              // 跟本页分组面板同一档圆角。
              radius: 12,
            ),
            const SizedBox(height: 8),
            Text(
              '$scopeLabel · 按截止日统计，点日期可换天',
              style: const TextStyle(color: _planMuted, fontSize: AppType.bodySize),
            ),
            const SizedBox(height: 18),
            // 只有班主任能改科目范围；任课老师的数据本来就是本科目。
            if (isHead) ...[
              _SubjectMultiPicker(
                selected: _selectedSubjects,
                onChanged: (next) => setState(() => _selectedSubjects = next),
              ),
              const SizedBox(height: 18),
            ],
            _PlanSectionHeader(
              title: '完成状态',
              meta: {
                ClassProgressCompletion.all: '全部作业',
                ClassProgressCompletion.finished: '只看全完成',
                ClassProgressCompletion.unfinished: '只看有未完成',
              }[_completion],
            ),
            const SizedBox(height: 10),
            _PlanPanel(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final value in ClassProgressCompletion.values)
                        _PlanChip(
                          {
                            ClassProgressCompletion.all: '全部',
                            ClassProgressCompletion.finished: '全部完成',
                            ClassProgressCompletion.unfinished: '有未完成',
                          }[value]!,
                          selected: _completion == value,
                          onTap: () => setState(() => _completion = value),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _PlanSectionHeader(
              title: '完成情况',
              meta: groups.isEmpty
                  ? '没有命中'
                  : '${groups.length} 名学生 · '
                        '${groups.where((g) => g.allFinished).length} 人全完成',
            ),
            const SizedBox(height: 10),
            if (groups.isEmpty)
              _PlanPanel(
                children: [
                  _emptyPlanHint(
                    '$dayLabel这个范围内没有符合条件的作业',
                    '空结果不是加载失败；可换日期、科目或完成状态',
                  ),
                ],
              )
            else
              for (final group in groups) ...[
                _StudentProgressCard(
                  group: group,
                  onTap: () => Get.to(
                    () => _ClassProgressDetailPage(
                      group: group,
                      dayLabel: dayLabel,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
          ],
        ),
      );
    });
  }

  /// 班级公告：班主任发/撤回，本班所有人都能看。
  Widget _buildNoticePage() {
    return Obx(() {
      final selected = controller.classrooms
          .where((x) => x.id == _selectedClassId)
          .toList();
      final isHead = selected.isNotEmpty && selected.first.isHead;
      if (controller.classrooms.isEmpty && !controller.busy.value) {
        return _noClassHint();
      }
      return RefreshIndicator(
        onRefresh: () async {
          if (_selectedClassId != null) {
            await controller.loadAnnouncements(_selectedClassId!);
          }
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 96),
          children: [
            _PlanPageHeader(
              title: '班级公告',
              meta: '${controller.announcements.length} 条',
            ),
            const SizedBox(height: 20),
            if (controller.message.value.isNotEmpty) ...[
              const SizedBox(height: 14),
              _planMessageBanner(),
            ],
            const SizedBox(height: 18),
            if (isHead) ...[
              const _PlanSectionHeader(title: '发布公告', meta: '仅班主任'),
              const SizedBox(height: 10),
              _PlanPanel(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _noticeController,
                          maxLength: 500,
                          maxLines: 3,
                          style: const TextStyle(
                            color: _planInk,
                            fontSize: AppType.bodySize,
                            height: 1.35,
                          ),
                          decoration: InputDecoration(
                            hintText: '例如：本周三前交作业',
                            hintStyle: const TextStyle(
                              color: _planMuted,
                              fontSize: AppType.bodySize,
                            ),
                            filled: true,
                            fillColor: Colors.white,
                            counterStyle: const TextStyle(
                              color: _planMuted,
                              fontSize: AppType.captionSize,
                            ),
                            contentPadding: const EdgeInsets.fromLTRB(
                              12,
                              10,
                              12,
                              10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: const BorderSide(
                                color: _planPanelBorder,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: const BorderSide(
                                color: _planPanelBorder,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: const BorderSide(
                                color: _planBlue,
                                width: 1.4,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Text(
                              '有效期',
                              style: TextStyle(
                                color: _planMuted,
                                fontSize: AppType.labelSize,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final days in const [1, 3, 7, 30])
                                    _PlanChip(
                                      '$days 天',
                                      selected: _noticeDays == days,
                                      onTap: () =>
                                          setState(() => _noticeDays = days),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _PlanPrimaryButton(
                          label: '发布到班级',
                          icon: Icons.send,
                          onTap: controller.busy.value
                              ? null
                              : () async {
                                  final ok = await controller
                                      .publishAnnouncement(
                                        _selectedClassId!,
                                        _noticeController.text,
                                        expiresInDays: _noticeDays,
                                      );
                                  if (ok) _noticeController.clear();
                                },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
            ],
            _PlanSectionHeader(
              title: '当前公告',
              meta: controller.announcements.isEmpty
                  ? '暂无'
                  : '${controller.announcements.length} 条',
            ),
            const SizedBox(height: 10),
            _PlanPanel(
              children: [
                if (controller.announcements.isEmpty)
                  _emptyPlanRow('当前没有公告')
                else
                  for (final notice in controller.announcements)
                    _noticeRow(notice, isHead: isHead),
              ],
            ),
            if (controller.announcementHistory.isNotEmpty) ...[
              const SizedBox(height: 18),
              // 过期公告**不再出现在学生的班级公共区**，但老师仍要能翻到：
              // 「上周布置过什么」是真实需求，所以这里只给老师看。
              _PlanSectionHeader(
                title: '历史公告',
                meta: '${controller.announcementHistory.length} 条已过期',
              ),
              const SizedBox(height: 10),
              _PlanPanel(
                children: [
                  for (final notice in controller.announcementHistory)
                    _noticeRow(notice, isHead: isHead),
                ],
              ),
            ],
          ],
        ),
      );
    });
  }

  /// 公告一行：内容可能两三行，所以不复用只按单行省略的 [_PlanRow]。
  ///
  /// 第二行是「作者 · 发布时间 · 有效期」。过期的那条走红字，因为它在学生那边
  /// 已经**不再显示**了 —— 老师看到灰色小字会误以为学生还看得到。
  Widget _noticeRow(ClassAnnouncementModel notice, {required bool isHead}) {
    final time = notice.createdAt?.toLocal().toString().substring(0, 16) ?? '';
    final expires = notice.expiresAt;
    final validity = notice.expired
        ? '已过期'
        : expires == null
        ? '长期有效'
        : '有效至 ${expires.toLocal().toString().substring(0, 16)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _planSwatch(notice.expired ? _planMuted : _planBlue),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  notice.content,
                  style: TextStyle(
                    color: notice.expired ? _planMuted : _planInk,
                    fontSize: AppType.bodySize,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '${notice.authorName} · $time · $validity',
                  style: TextStyle(
                    color: notice.expired ? _planRed : _planMuted,
                    fontSize: AppType.labelSize,
                  ),
                ),
              ],
            ),
          ),
          if (isHead)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: _PlanAction(
                '撤回',
                color: _planRed,
                onTap: controller.busy.value
                    ? null
                    : () => controller.retractAnnouncement(
                        _selectedClassId!,
                        notice.id,
                      ),
              ),
            ),
        ],
      ),
    );
  }

  /// 班级花名册：班主任可填/改班级内学号，任课老师只读。
  Widget _buildRosterPage() {
    return Obx(() {
      final selected = controller.classrooms
          .where((x) => x.id == _selectedClassId)
          .toList();
      final isHead = selected.isNotEmpty && selected.first.isHead;
      if (controller.classrooms.isEmpty && !controller.busy.value) {
        return _noClassHint();
      }
      return RefreshIndicator(
        onRefresh: () async {
          final id = _selectedClassId;
          if (id != null) await controller.loadMembers(id);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 96),
          children: [
            _PlanPageHeader(
              title: '班级花名册',
              meta: '${controller.members.length} 人',
            ),
            const SizedBox(height: 20),
            if (controller.message.value.isNotEmpty) ...[
              const SizedBox(height: 14),
              _planMessageBanner(),
            ],
            const SizedBox(height: 16),
            Text(
              isHead ? '班主任可改学号；学号只在本班使用，不会写进学生档案。' : '任课老师只读；学号由班主任维护。',
              style: const TextStyle(
                color: _planMuted,
                fontSize: AppType.bodySize,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 18),
            _PlanSectionHeader(
              title: '学生',
              meta: isHead ? '点格子改学号 · 按学号竖排' : '按学号竖排',
            ),
            const SizedBox(height: 10),
            _PlanPanel(
              children: [
                if (controller.members.isEmpty)
                  _emptyPlanRow('还没有学生加入')
                else
                  RosterTable(
                    members: controller.members,
                    onCellTap: isHead ? _editStudentNo : null,
                    busy: controller.busy.value,
                  ),
              ],
            ),
          ],
        ),
      );
    });
  }

  Future<void> _editStudentNo(ClassroomMemberModel member) async {
    final classroomId = _selectedClassId;
    if (classroomId == null) return;
    final editor = TextEditingController(text: member.studentNo);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('设置 ${member.name} 的学号'),
        content: TextField(
          controller: editor,
          autofocus: true,
          maxLength: 32,
          decoration: const InputDecoration(
            labelText: '班级内学号',
            hintText: '留空表示清除',
            counterText: '',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await controller.setStudentNo(
        classroomId,
        member.studentId,
        editor.text.trim(),
      );
    }
    editor.dispose();
  }

  List<Widget> _classDetail(ClassroomModel room) {
    // 进度数据跟随作业检查页选的日期，标题不能写死「今日」。
    final dayLabel = DayUtil.isSameDay(_selectedDate, DateTime.now())
        ? '今日'
        : '${_selectedDate.month}月${_selectedDate.day}日';
    final total = controller.progress.length;
    final done = controller.progress.where((x) => x.isFinished).length;
    final pending =
        controller.pendingStudents.length + controller.pendingTeachers.length;
    return [
      const SizedBox(height: 22),
      const _PlanSectionHeader(title: '本班概况', meta: '点卡片进对应页面'),
      const SizedBox(height: 10),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _PlanStatCard(
                title: '学生',
                meta: '${controller.members.length} 人',
                body: '花名册 · 按学号',
                link: '看花名册 ›',
                background: _planCardBlueBg,
                border: _planCardBlueBorder,
                accent: _planBlue,
                onTap: () => _goToTab(TeacherTab.roster, room),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _PlanStatCard(
                title: '今日完成',
                meta: total == 0 ? '暂无' : '$done/$total',
                body: '作业 · $dayLabel截止',
                link: '看检查 ›',
                background: _planCardTanBg,
                border: _planCardTanBorder,
                accent: _planTan,
                onTap: () => _goToTab(TeacherTab.homework, room),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _PlanStatCard(
                title: '任课老师',
                meta: '${controller.teachers.length} 位',
                body: '本科目 · 可转让',
                link: '看名单 ›',
                background: _planCardGreenBg,
                border: _planCardGreenBorder,
                accent: _planGreen,
                onTap: () => _scrollTo(_teacherSectionKey),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _PlanStatCard(
                title: '待确认',
                meta: pending == 0 ? '暂无' : '$pending 份',
                body: '入班 / 任课申请',
                link: pending == 0 ? '已处理完' : '去处理 ›',
                background: _planCardRedBg,
                border: _planCardRedBorder,
                accent: _planRed,
                onTap: pending == 0
                    ? null
                    : () => _scrollTo(_pendingSectionKey),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 22),
      _PlanSectionHeader(
        title: '班级设置',
        meta: room.isHead ? '只有班主任能改' : '仅班主任可改',
      ),
      const SizedBox(height: 10),
      _approvalPanel(room),
      if (room.isHead) ...[
        const SizedBox(height: 22),
        KeyedSubtree(
          key: _pendingSectionKey,
          child: _PlanSectionHeader(
            title: '待确认的学生申请',
            meta: controller.pendingStudents.isEmpty
                ? '暂无'
                : '${controller.pendingStudents.length} 份',
          ),
        ),
        const SizedBox(height: 10),
        _pendingStudentsPanel(room),
        const SizedBox(height: 22),
        _PlanSectionHeader(
          title: '待确认的老师申请',
          meta: controller.pendingTeachers.isEmpty
              ? '暂无'
              : '${controller.pendingTeachers.length} 份',
        ),
        const SizedBox(height: 10),
        _pendingTeachersPanel(room),
      ],
      const SizedBox(height: 22),
      KeyedSubtree(
        key: _teacherSectionKey,
        child: _PlanSectionHeader(
          title: '任课老师',
          meta: '${controller.teachers.length} 位',
        ),
      ),
      const SizedBox(height: 10),
      _teacherPanel(room),
      const SizedBox(height: 22),
      _PlanSectionHeader(
        title: '学生',
        meta: '${controller.members.length} 人 · 按学号',
      ),
      const SizedBox(height: 10),
      _studentPanel(),
      const SizedBox(height: 22),
      _PlanSectionHeader(
        title: '作业完成情况',
        meta: controller.progressIsHead.value
            ? '$dayLabel · 全部科目'
            : '$dayLabel · 仅${controller.progressSubject.value.isEmpty ? '我的科目' : controller.progressSubject.value}',
      ),
      const SizedBox(height: 10),
      _progressPanel(),
    ];
  }

  /// 入班认证开关：只有班主任能改；任课老师只看到当前状态。
  Widget _approvalPanel(ClassroomModel room) {
    return _PlanPanel(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
          child: Row(
            children: [
              _planSwatch(room.requireApproval ? _planGreen : _planMuted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '加入班级需要认证',
                      style: TextStyle(
                        color: _planInk,
                        fontSize: AppType.bodySize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      room.requireApproval ? '学生申请后要班主任通过才进班' : '学生凭班级号申请即加入',
                      style: const TextStyle(color: _planMuted, fontSize: AppType.bodySize),
                    ),
                  ],
                ),
              ),
              if (room.isHead)
                Switch(
                  value: room.requireApproval,
                  onChanged: controller.busy.value
                      ? null
                      : (value) => controller.setApproval(room.id, value),
                )
              else
                Text(
                  room.requireApproval ? '已开启' : '未开启',
                  style: const TextStyle(color: _planMuted, fontSize: AppType.bodySize),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 待确认的学生申请。审批词表复用老师的 approve/reject，值与服务端逐字一致。
  Widget _pendingStudentsPanel(ClassroomModel room) {
    if (!room.isHead) return const SizedBox.shrink();
    return _PlanPanel(
      children: [
        if (controller.pendingStudents.isEmpty)
          _emptyPlanRow('没有待确认的申请')
        else
          for (final student in controller.pendingStudents)
            _PlanRow(
              leading: _planSwatch(_planBlue),
              title: student.name,
              subtitle: student.requestedAt == null
                  ? '学生入班申请'
                  : '申请于 ${student.requestedAt!.toLocal().toString().substring(0, 16)}',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PlanAction(
                    '拒绝',
                    color: _planMuted,
                    onTap: controller.busy.value
                        ? null
                        : () => controller.decideStudent(
                            room.id,
                            student.memberId,
                            ClassTeacherDecision.reject,
                          ),
                  ),
                  const SizedBox(width: 4),
                  _PlanAction(
                    '通过',
                    color: _planBlue,
                    filled: true,
                    onTap: controller.busy.value
                        ? null
                        : () => controller.decideStudent(
                            room.id,
                            student.memberId,
                            ClassTeacherDecision.approve,
                          ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _pendingTeachersPanel(ClassroomModel room) {
    return _PlanPanel(
      children: [
        if (controller.pendingTeachers.isEmpty)
          _emptyPlanRow('没有待确认的申请')
        else
          for (final teacher in controller.pendingTeachers)
            _PlanRow(
              leading: _planSwatch(_swatchFor(teacher.subject)),
              title: teacher.name,
              subtitle: '${teacher.subject} · 任课申请',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PlanAction(
                    '拒绝',
                    color: _planMuted,
                    onTap: () => controller.decideTeacher(
                      room.id,
                      teacher.teacherId,
                      ClassTeacherDecision.reject,
                    ),
                  ),
                  const SizedBox(width: 4),
                  _PlanAction(
                    '通过',
                    color: _planBlue,
                    filled: true,
                    onTap: () => controller.decideTeacher(
                      room.id,
                      teacher.teacherId,
                      ClassTeacherDecision.approve,
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _teacherPanel(ClassroomModel room) {
    return _PlanPanel(
      children: [
        if (controller.teachers.isEmpty)
          _emptyPlanRow('还没有其他任课老师')
        else
          for (final teacher in controller.teachers)
            _PlanRow(
              leading: _planSwatch(_swatchFor(teacher.subject)),
              title: teacher.name,
              subtitle: '${teacher.subject} · 任课老师',
              trailing: room.isHead
                  ? _PlanAction(
                      '转让班主任',
                      color: _planBlue,
                      onTap: () async {
                        final ok = await controller.transferHead(
                          room.id,
                          teacher.teacherId,
                        );
                        if (ok && mounted) await _openSelected(room.id);
                      },
                    )
                  : const Text(
                      '任课',
                      style: TextStyle(color: _planMuted, fontSize: AppType.bodySize),
                    ),
            ),
      ],
    );
  }

  Widget _studentPanel() {
    return _PlanPanel(
      children: [
        if (controller.members.isEmpty)
          _emptyPlanRow('还没有学生加入')
        else
          for (final member in controller.members)
            _PlanRow(
              leading: _studentAvatar(member.name),
              // 学生 id 是内部主键，不是给人看的；花名册只认班级内学号。
              title: member.studentNo.isEmpty
                  ? member.name
                  : '${member.name} · ${member.studentNo}',
              trailing: const Text(
                '已入班',
                style: TextStyle(
                  color: _planGreen,
                  fontSize: AppType.bodySize,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
      ],
    );
  }

  Widget _progressPanel() {
    return _PlanPanel(
      children: [
        if (controller.progress.isEmpty)
          _emptyPlanRow('今天还没有符合条件的作业')
        else
          for (final item in controller.progress)
            _PlanRow(
              leading: _planSwatch(
                item.isFinished
                    ? _planGreen
                    : (item.isNeedsUpdate
                        ? _planTan
                        : (item.isSubmitted ? _planBlue : _planTan)),
              ),
              title: '${item.studentName} · ${item.title}',
              subtitle:
                  '${item.subject}'
                  '${item.fromClass ? ' · 班级作业' : ''}'
                  '${item.score != null ? ' · ${item.score}分' : ''}',
              trailing: Text(
                item.progressLabel,
                style: TextStyle(
                  color: item.isFinished
                      ? _planGreen
                      : (item.isNeedsUpdate
                          ? _planTan
                          : (item.isSubmitted ? _planBlue : _planTan)),
                  fontSize: AppType.bodySize,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
      ],
    );
  }

  Widget _studentAvatar(String name) {
    final initial = name.isEmpty ? '?' : name.substring(0, 1);
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _planBlue.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Text(
        initial,
        style: const TextStyle(
          color: _planBlue,
          fontSize: AppType.bodySize,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _planMessageBanner() {
    final text = controller.message.value;
    final ok = text.startsWith('已');
    final color = ok ? _planGreen : _planRed;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: color, fontSize: AppType.bodySize)),
          ),
        ],
      ),
    );
  }
}

/// 页面大标题：左边 26 号粗体，右边一行灰色说明，跟「计划」页一致。
class _PlanPageHeader extends StatelessWidget {
  const _PlanPageHeader({required this.title, this.meta});

  final String title;
  final String? meta;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(
        title,
        style: const TextStyle(
          color: _planInk,
          fontSize: AppType.headlineSize,
          fontWeight: FontWeight.w800,
        ),
      ),
      const Spacer(),
      if (meta != null)
        Text(meta!, style: const TextStyle(color: _planMuted, fontSize: AppType.bodySize)),
    ],
  );
}

/// 「计划」页同款小节标题：左边深色粗标题，右边灰色说明。
class _PlanSectionHeader extends StatelessWidget {
  const _PlanSectionHeader({required this.title, this.meta});

  final String title;
  final String? meta;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(
        title,
        style: const TextStyle(
          color: _planInk,
          fontSize: AppType.titleSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      const Spacer(),
      if (meta != null)
        Text(meta!, style: const TextStyle(color: _planMuted, fontSize: AppType.bodySize)),
    ],
  );
}

/// 近白分组面板：一列行 + 细分隔线，跟参考页的「学科范围」一致。
class _PlanPanel extends StatelessWidget {
  const _PlanPanel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: _planPanelBg,
      borderRadius: BorderRadius.circular(AppRadius.md),
      border: Border.all(color: _planPanelBorder, width: 0.8),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            const Divider(
              height: 0.8,
              thickness: 0.8,
              indent: 14,
              endIndent: 14,
              color: _planDivider,
            ),
          children[i],
        ],
      ],
    ),
  );
}

/// 面板里的一行：彩色小方块/头像 + 标题/说明 + 右侧动作。
class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.title,
    this.leading,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.selected = false,
  });

  final String title;
  final Widget? leading;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? _planBlue.withValues(alpha: 0.08) : Colors.transparent,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 10)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _planInk,
                      fontSize: AppType.bodySize,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _planMuted,
                        fontSize: AppType.bodySize,
                        height: 1.25,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    ),
  );
}

/// 行尾小动作：拒绝用灰字，通过用蓝底白字。
class _PlanAction extends StatelessWidget {
  const _PlanAction(
    this.text, {
    required this.color,
    this.filled = false,
    this.onTap,
  });

  final String text;
  final Color color;
  final bool filled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onTap == null ? 0.45 : 1,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: filled
            ? BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              )
            : null,
        child: Text(
          text,
          style: TextStyle(
            color: filled ? Colors.white : color,
            fontSize: AppType.labelSize,
            fontWeight: filled ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );
}

/// 「今天出什么」同款浅色卡：彩底细边、彩色标题/右上角/底部链接、深色正文。
class _PlanStatCard extends StatelessWidget {
  const _PlanStatCard({
    required this.title,
    required this.meta,
    required this.body,
    required this.link,
    required this.background,
    required this.border,
    required this.accent,
    this.onTap,
  });

  final String title;
  final String meta;
  final String body;
  final String link;
  final Color background;
  final Color border;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: background,
    borderRadius: BorderRadius.circular(AppRadius.md),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: border, width: 0.9),
        ),
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _planSwatch(accent, size: 8),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: accent,
                      fontSize: AppType.bodySize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(meta, style: TextStyle(color: accent, fontSize: AppType.labelSize)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              body,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _planInk,
                fontSize: AppType.bodySize,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 9),
            Text(
              link,
              style: TextStyle(
                color: accent,
                fontSize: AppType.bodySize,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _planSwatch(Color color, {double size = 9}) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(AppRadius.sm),
  ),
);

Widget _emptyPlanRow(String text) => Padding(
  padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
  child: Text(text, style: const TextStyle(color: _planMuted, fontSize: AppType.bodySize)),
);

/// 空结果：一行主文案 + 一行灰色解释（「空不是加载失败」这类）。
Widget _emptyPlanHint(String text, String hint) => Padding(
  padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        text,
        style: const TextStyle(color: _planInk, fontSize: AppType.bodySize, height: 1.3),
      ),
      const SizedBox(height: 4),
      Text(
        hint,
        style: const TextStyle(color: _planMuted, fontSize: AppType.labelSize, height: 1.3),
      ),
    ],
  ),
);

/// 面板内的轻量选择块：选中蓝底白字，未选中白底灰边。
class _PlanChip extends StatelessWidget {
  const _PlanChip(this.text, {required this.selected, this.onTap});

  final String text;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? _planBlue : Colors.white,
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
            color: selected ? _planBlue : _planSubjBorder,
            width: 0.8,
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: selected ? Colors.white : _planMuted,
            fontSize: AppType.labelSize,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );
}

/// 面板底部的主按钮：整行宽、蓝底、圆角 10。
class _PlanPrimaryButton extends StatelessWidget {
  const _PlanPrimaryButton({
    required this.label,
    required this.icon,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: onTap == null ? _planBlue.withValues(alpha: 0.4) : _planBlue,
    borderRadius: BorderRadius.circular(AppRadius.md),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox(
        height: 42,
        width: double.infinity,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: Colors.white),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: AppType.bodySize,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 班主任专用科目多选：一行标题 + 自适应换行的小 chip。
///
/// 原来是四组 ExpansionTile + GridView，纵向吃掉近 350px，把下面的
/// 完成情况挤得只剩一屏尾。现在按 [kTeacherSubjectGroups] 的扁平顺序平铺：
/// 空集仍是「全部科目」，点 chip 即切，不用先展开分组再用 Checkbox 勾。
/// Wrap 不会抢页面 ListView 的滚动。
class _SubjectMultiPicker extends StatelessWidget {
  const _SubjectMultiPicker({required this.selected, required this.onChanged});

  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  void _toggle(String subject, bool checked) {
    final next = Set<String>.from(selected);
    if (checked) {
      next.add(subject);
    } else {
      next.remove(subject);
    }
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final subjects = kTeacherSubjectGroups
        .expand((group) => group.subjects)
        .toList();
    final summary = selected.isEmpty ? '全部' : '已选 ${selected.length} 科';
    return Container(
      key: const Key('subject-picker'),
      decoration: BoxDecoration(
        // 白底 + 浅色细线：跟参考页「学科范围」那块一样，是框住而不是重底色。
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: _planSubjBorder, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _planSwatch(_planBlue, size: 8),
                const SizedBox(width: 7),
                const Expanded(
                  child: Text(
                    '科目（可多选）',
                    style: TextStyle(
                      color: _planInk,
                      fontSize: AppType.bodySize,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  summary,
                  style: const TextStyle(color: _planMuted, fontSize: AppType.labelSize),
                ),
                const SizedBox(width: 4),
                _PlanAction(
                  '清空',
                  color: _planBlue,
                  onTap: selected.isEmpty ? null : () => onChanged(<String>{}),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final subject in subjects)
                  _SubjectBox(
                    subject: subject,
                    selected: selected.contains(subject),
                    onTap: () => _toggle(subject, !selected.contains(subject)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 单科小框：未选是白底浅灰细边，选中是浅蓝底蓝边 + 前置小勾。
/// 自适应文字宽度，好点又不占整行；字号跟完成状态 chip 同一档。
class _SubjectBox extends StatelessWidget {
  const _SubjectBox({
    required this.subject,
    required this.selected,
    required this.onTap,
  });

  final String subject;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? _planBlue.withValues(alpha: 0.10) : Colors.white,
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
            color: selected
                ? _planBlue.withValues(alpha: 0.45)
                : _planSubjBorder,
            width: 0.8,
          ),
        ),
        // Wrap 给的是无上限宽度；这里必须让 Row 自己收窄，
        // 用 Expanded 会直接抛「unbounded width」而不是挤成两行。
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              const Icon(Icons.check, size: 11, color: _planBlue),
              const SizedBox(width: 2),
            ],
            Text(
              subject,
              style: TextStyle(
                color: selected ? _planBlue : _planInk,
                fontSize: AppType.labelSize,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ErrorHint extends StatelessWidget {
  const _ErrorHint({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off, size: 40, color: AppColors.textMuted),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => Get.find<ClassroomController>().loadFor('teacher'),
            child: const Text('重试'),
          ),
        ],
      ),
    ),
  );
}

/// 完成情况里的一个学生：彩底细边小卡，一行写完「谁 + 完成/完成待修改/哪几科没完成」。
///
/// 用彩色边框卡而不是表格线，是因为这一页其余部分都是「浅色卡 + 细边」，
/// 突然插一张真表格会在视觉上断层；而学生一行本来就是一条记录。
class _StudentProgressCard extends StatelessWidget {
  const _StudentProgressCard({required this.group, required this.onTap});

  final ClassProgressGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final done = group.allFinished;
    final pending = group.unfinishedSubjects;
    // 三态：真没交→红；已交但待更正/批改中→琥珀；全完成→绿。
    // 🔴 needFix 有提交时间，学生确实交了，不能因为 !isFinished 就挂红牌写未完成。
    final background = done
        ? _planCardGreenBg
        : (pending.isNotEmpty ? _planCardRedBg : _planCardTanBg);
    final border = done
        ? _planCardGreenBorder
        : (pending.isNotEmpty ? _planCardRedBorder : _planCardTanBorder);
    final accent = done
        ? _planGreen
        : (pending.isNotEmpty ? _planRed : _planTan);
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: border, width: 0.9),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              _planSwatch(accent, size: 8),
              const SizedBox(width: 8),
              // 姓名与状态按 3:4 分剩余宽度，两边都能收缩；
              // 写死宽度在窄屏上会把「未完成：数学、英语」挤掉。
              Flexible(
                flex: 3,
                child: Text(
                  group.studentName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _planInk,
                    fontSize: AppType.bodySize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                flex: 4,
                child: Text(
                  group.completionLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: accent,
                    fontSize: AppType.labelSize,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Icon(Icons.chevron_right, size: 16, color: _planMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单个学生的作业明细页：谁、几科完成、每份作业什么状态。
class _ClassProgressDetailPage extends StatelessWidget {
  const _ClassProgressDetailPage({required this.group, required this.dayLabel});

  final ClassProgressGroup group;
  final String dayLabel;

  @override
  Widget build(BuildContext context) {
    final done = group.allFinished;
    final pending = group.unfinishedSubjects;
    final accent = done
        ? _planGreen
        : (pending.isNotEmpty ? _planRed : _planTan);
    return Scaffold(
      backgroundColor: _planPageBg,
      appBar: AppBar(
        backgroundColor: _planPageBg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: _planInk,
        elevation: 0,
        title: const Text(
          '作业明细',
          style: TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
        children: [
          _PlanPageHeader(
            title: group.studentName,
            meta: '$dayLabel · ${group.finishedCount}/${group.items.length} 完成',
          ),
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: done
                  ? _planCardGreenBg
                  : (pending.isNotEmpty ? _planCardRedBg : _planCardTanBg),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: done
                    ? _planCardGreenBorder
                    : (pending.isNotEmpty ? _planCardRedBorder : _planCardTanBorder),
                width: 0.9,
              ),
            ),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              children: [
                _planSwatch(accent, size: 8),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    done
                        ? '完成，共 ${group.items.length} 科'
                        : (pending.isNotEmpty
                            ? '还有 ${pending.length} 科没完成：${pending.join('、')}'
                            : '已交齐，${group.needsUpdateSummary}'),
                    style: const TextStyle(
                      color: _planInk,
                      fontSize: AppType.bodySize,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _PlanSectionHeader(title: '作业明细', meta: dayLabel),
          const SizedBox(height: 10),
          _PlanPanel(
            children: [
              for (final item in group.items)
                _PlanRow(
                  leading: _planSwatch(
                    item.isFinished
                        ? _planGreen
                        : (item.isNeedsUpdate
                            ? _planTan
                            : (item.isSubmitted ? _planBlue : _planRed)),
                  ),
                  title: '${item.subject} · ${item.title}',
                  subtitle:
                      '${item.fromClass ? '班级作业' : '个人作业'}'
                      '${item.score != null ? ' · ${item.score}分' : ''}',
                  trailing: Text(
                    item.progressLabel,
                    style: TextStyle(
                      color: item.isFinished
                          ? _planGreen
                          : (item.isNeedsUpdate
                              ? _planTan
                              : (item.isSubmitted ? _planBlue : _planRed)),
                      fontSize: AppType.labelSize,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
