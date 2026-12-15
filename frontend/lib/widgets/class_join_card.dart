import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../constants/app_colors.dart';
import '../controllers/classroom_controller.dart';
import '../design/tokens.dart';

/// 凭 8 位班级号加入班级（学生）或加入其他班级（老师）。
///
/// 2026-12-03：学生入口从「个人信息」搬到「伴学结伴」——结伴页本来就是
/// 「和谁有关系」的地方，班级也是关系的一种。老师端的 `role: 'teacher'`
/// 实例化已在后续整理中移除：全仓当前只有
/// `binding_page.dart` 的 `ClassJoinCard(role: 'student')` 一处在用；
/// [role] 保留 teacher 分支是为了老师端将来复用同一份组件与文案。
///
/// 是否要班主任确认由**目标班级**的开关决定，客户端不预判 —— 只把服务端
/// 返回的 pending / inClass 显示成对应文案。
class ClassJoinCard extends StatefulWidget {
  const ClassJoinCard({super.key, required this.role});

  /// `student` = 学生申请入班；`teacher` = 老师申请加入其他班。
  final String role;

  @override
  State<ClassJoinCard> createState() => _ClassJoinCardState();
}

class _ClassJoinCardState extends State<ClassJoinCard> {
  final _codeController = TextEditingController();
  late final ClassroomController _controller;

  bool get _isTeacher => widget.role == 'teacher';

  @override
  void initState() {
    super.initState();
    // 班级页/老师首页可能已经注册过；直接 Get.put 会拿到同一个实例（不会重置数据）。
    _controller = Get.isRegistered<ClassroomController>()
        ? Get.find<ClassroomController>()
        : Get.put(ClassroomController());
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      Get.snackbar('加入班级', '请输入 8 位班级号');
      return;
    }
    final ok = _isTeacher
        ? await _controller.applyTeacher(code)
        : await _controller.apply(code);
    if (ok && mounted) _codeController.clear();
    Get.snackbar('加入班级', _controller.message.value);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.class_outlined,
                color: AppColors.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                _isTeacher ? '按班级号加入其他班级' : '按班级号加入班级',
                style: const TextStyle(
                  fontSize: AppType.titleSize,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _codeController,
                  maxLength: 8,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    hintText: '8 位班级号',
                    counterText: '',
                    border: OutlineInputBorder(),
                    filled: true,
                    fillColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Obx(
                () => ElevatedButton(
                  onPressed: _controller.busy.value ? null : _apply,
                  child: const Text('申请'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _isTeacher
                ? '申请后要班主任确认才进班；可加入多个班。'
                : '输入老师给的 8 位班级号。是否要班主任确认由该班设置；如需认证，申请后要等通过。',
            style: const TextStyle(fontSize: AppType.labelSize, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
