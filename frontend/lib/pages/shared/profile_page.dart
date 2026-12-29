import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../constants/grades.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/point_controller.dart';
import '../../controllers/profile_controller.dart';
import '../../models/subject_scope.dart';
import '../../models/user_profile_model.dart';
import '../../widgets/point_widgets.dart';
import 'point_ledger_page.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final nameController = TextEditingController();
  final bioController = TextEditingController();
  String gender = '未填写';
  String grade = '未填写';
  String term = '未填写';
  String subject = '数学';
  final selectedHobbies = <String>{};
  final hobbies = const ['阅读', '运动', '音乐', '绘画', '编程', '旅行'];
  final profileController = Get.put(ProfileController());

  @override
  void initState() {
    super.initState();
    final user = Get.find<AuthController>().currentUser.value;
    if (user != null) {
      // 积分卡要有数字可显示，先把账本拉一遍。
      // 学生端在 `StudentController.loadData` 里已经拉过，这里只是兜底 ——
      // 直接进个人信息页（例如从通知跳过来）时也不会看到空余额。
      PointController.to.loadFor(user.id);
      profileController.load(user.id).then((_) {
        final profile = profileController.profile.value;
        if (!mounted || profile == null) return;
        setState(() {
          nameController.text = profile.name;
          bioController.text = profile.bio;
          gender = profile.gender.isEmpty ? '未填写' : profile.gender;
          // 老档案里若存过「七年级」这类别名，先归一；下拉的 initialValue
          // 必须是 items 里的值，否则 DropdownButtonFormField 会抛断言。
          grade = profileInitialGrade(profile.grade);
          term = kTermOptions.contains(profile.term.trim())
              ? profile.term.trim()
              : kGradeUnset;
          final subjectRaw = profile.subject.isNotEmpty
              ? profile.subject
              : (user.subject.isNotEmpty ? user.subject : '数学');
          subject = kSubjectNames.contains(subjectRaw) ? subjectRaw : '数学';
          selectedHobbies
            ..clear()
            ..addAll(profile.hobbies);
        });
      });
    }
  }

  @override
  void dispose() {
    nameController.dispose();
    bioController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = Get.find<AuthController>().currentUser.value;
    final isStudent = user?.role == 'student';

    return Scaffold(
      appBar: AppBar(title: const Text('个人信息设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 积分只对学生本人展示：家长的积分入口在家长端「积分」页，
          // 那里能切孩子、能设分值，个人信息页放一份反而会让人以为
          // 这里是改分值的地方。
          if (isStudent && user != null) ...[
            Obx(() {
              final points = PointController.to;
              return PointBalanceCard(
                account: points.account.value,
                title: '我的积分',
                subtitle: '交作业、运动、打卡、复习都能赚积分',
                onOpenLedger: () => Get.to(
                  () => PointLedgerPage(
                    studentId: user.id,
                    subjectName: nameController.text.trim(),
                  ),
                ),
              );
            }),
            const SizedBox(height: 16),
            // 2026-12-25 职责重排：萌宠入口从这一页搬去「我的 > 萌宠」
            // （`/pet-center`，见 `me_tab.dart` 与 `pet_center_page.dart`）。
            // 这一页只留「我是谁」；萌宠的领养 / 喂养 / 兑换 / 互动都在
            // 萌宠中心页完成。注册点同步前移：`StudentHomePage.initState`
            // 与 `PetCenterPage.initState` 各自幂等注册，这里不再重复。
          ],
          TextField(
            controller: nameController,
            decoration: const InputDecoration(
              labelText: '名称',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            initialValue: gender,
            decoration: const InputDecoration(
              labelText: '性别',
              border: OutlineInputBorder(),
            ),
            items: const ['未填写', '男', '女', '其他']
                .map((item) => DropdownMenuItem(value: item, child: Text(item)))
                .toList(),
            onChanged: (value) => setState(() => gender = value ?? '未填写'),
          ),
          const SizedBox(height: 14),
          if (user?.role == 'teacher')
            DropdownButtonFormField<String>(
              initialValue: subject,
              decoration: const InputDecoration(
                labelText: '任教学科',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final s in kSubjectNames)
                  DropdownMenuItem<String>(value: s, child: Text(s)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => subject = value);
              },
            ),
          if (user?.role == 'teacher') const SizedBox(height: 14),
          if (isStudent)
            DropdownButtonFormField<String>(
              initialValue: grade,
              decoration: const InputDecoration(
                labelText: '年级',
                border: OutlineInputBorder(),
              ),
              // 年级只有 [kGradeOptions] 一份真值：教材/词表导入弹窗、
              // 错题归档顺序都读它。抄一份就会重新长出「初一 vs 七年级」。
              items: <String>[kGradeUnset, ...kGradeOptions]
                  .map(
                    (item) =>
                        DropdownMenuItem(value: item, child: Text(item)),
                  )
                  .toList(),
              onChanged: (value) => setState(() => grade = value ?? '未填写'),
            ),
          if (isStudent) const SizedBox(height: 14),
          if (isStudent)
            DropdownButtonFormField<String>(
              initialValue: term,
              decoration: const InputDecoration(
                labelText: '学期',
                helperText: '错题会按「年级 + 学期」归档，升级后历史错题仍留在原学期',
                border: OutlineInputBorder(),
              ),
              items: const {'未填写': '未填写', '上': '上学期', '下': '下学期'}.entries
                  .map(
                    (entry) => DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => term = value ?? '未填写'),
            ),
          if (isStudent) const SizedBox(height: 14),
          const Text(
            '兴趣爱好（可多选）',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: hobbies
                .map(
                  (item) => FilterChip(
                    label: Text(item),
                    selected: selectedHobbies.contains(item),
                    onSelected: (selected) {
                      setState(() {
                        if (selected) {
                          selectedHobbies.add(item);
                        } else {
                          selectedHobbies.remove(item);
                        }
                      });
                    },
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: bioController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: '个人简介',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: user == null ? null : () => _save(user.id),
              child: const Text('保存个人信息'),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '家长端不要求填写年级，学生端年级用于后续学习内容匹配。',
            style: TextStyle(color: AppColors.textMuted),
          ),
          // 🔴 这一页只留「我是谁」。朗读偏好、账号与安全、ima 同步、
          // 版本更新、退出登录全部搬去「设置」(`/settings`) —— 见
          // `settings_page.dart`。一个语义只留一个入口：两处都放的话，
          // 文案与状态会各自演化，最后没人知道该信哪一份。
          //
          // 「和谁有关系」也整段不在这里：学生凭号入班的入口
          // （`ClassJoinCard(role: 'student')`）在「伴学结伴」页。
        ],
      ),
    );
  }

  Future<void> _save(String userId) async {
    if (nameController.text.trim().isEmpty) {
      Get.snackbar('提示', '名称不能为空');
      return;
    }
    await profileController.saveProfile(
      UserProfileModel(
        userId: userId,
        name: nameController.text.trim(),
        gender: gender == '未填写' ? '' : gender,
        grade: grade == '未填写' ? '' : grade,
        term: term == '未填写' ? '' : term,
        subject: Get.find<AuthController>().currentUser.value?.role == 'teacher'
            ? subject
            : '',
        hobbies: selectedHobbies.toList(),
        bio: bioController.text.trim(),
      ),
    );
    Get.snackbar('保存成功', '个人信息已写入数据库');
  }
}
