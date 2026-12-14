import 'package:flutter/material.dart';

import '../../../constants/app_colors.dart';
import '../../../controllers/parent_controller.dart';
import '../../../design/tokens.dart';

/// 孩子选择器（卡片样式）：用于每日点评等**表单页**顶部。
///
/// ⚠️ 它已经不在家长首页上（2026-12-03 去掉）：首页顶栏本来就有下拉，
/// 正文里再摆一张「选择孩子」卡是同一件事的第二个入口，还会把正文压下去。
/// 但每日点评这类页面没有顶栏下拉的上下文，仍然需要它 ——
/// 所以是「从首页撤掉」，不是删除组件。
class ChildSelectorCard extends StatelessWidget {
  final List<ParentChild> students;
  final String selectedId;
  final ValueChanged<String> onSelect;

  const ChildSelectorCard({
    super.key,
    required this.students,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '选择孩子',
            style: TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: students
                .map(
                  (child) => ChoiceChip(
                    label: Text(child.name),
                    selected: child.id == selectedId,
                    showCheckmark: false,
                    selectedColor: AppColors.primary,
                    labelStyle: TextStyle(
                      color: child.id == selectedId
                          ? Colors.white
                          : AppColors.text,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => onSelect(child.id),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}

/// 孩子选择器（顶栏紧凑下拉）：家长端全局切换查看的孩子。
///
/// ## 2026-12-03 的改版
///
/// 原来这里是一个**主色实心胶囊 + 17 号白字**，首页正文里还有一个
/// 「选择孩子」卡片（`ChildSelectorCard`）—— 同一件事两个入口，而且
/// 卡片和顶栏的视觉权重都比页面正文重。真机反馈是：
///
/// > 有个选择孩子的方框，这个可以去掉了，这上头已经有个下拉框可以选择孩子。
/// > 但这个输入框风格要调整，变小变精致，字体也要和截图里的粗体小字体一样。
///
/// 所以：首页那张卡片拿掉（组件本身留着 —— 每日点评这类没有顶栏下拉的
/// 页面还要用），这个下拉成为**首页的唯一入口**，
/// 换成与「计划」页同一套的近白面板 + 细描边 + 13 号深色粗体。
///
/// ⚠️ 变小不等于可以省略名字 —— 名字是这一屏唯一的信息
/// （家长要靠它确认「现在看的是哪个孩子」）。宽度不够时缩名字，
/// 不能撑破标题行：`parent_app_bar_test.dart` 按真机宽度钉着这两件事。
class ChildSelectorDropdown extends StatelessWidget {
  final List<ParentChild> students;
  final String selectedId;
  final ValueChanged<String> onSelect;

  const ChildSelectorDropdown({
    super.key,
    required this.students,
    required this.selectedId,
    required this.onSelect,
  });

  /// 与「计划」页同一套色值（`teacher_home_page.dart` 里的 `_plan*`）：
  /// 近白面板底、细描边、深色墨字、蓝色点缀。这里不 import 那边的私有常量，
  /// 因为它们是教师页的私有实现细节，跨页引用会让「改一处、另一处跟着变」
  /// 变成一种没人知道的耦合。
  static const _panelBg = AppColors.neutralSurface;
  static const _panelBorder = AppColors.neutralBorder;
  static const _ink = AppColors.darkInk;
  static const _muted = AppColors.textMuted;
  static const _accent = AppColors.linkBlue;

  @override
  Widget build(BuildContext context) {
    final selected = students.firstWhere(
      (child) => child.id == selectedId,
      orElse: () => students.first,
    );

    return Container(
      // 高度由内容和 `isDense` 决定，约 30dp —— 顶栏 56dp 里只占一条细带。
      padding: const EdgeInsets.only(left: 9, right: 3),
      decoration: BoxDecoration(
        color: _panelBg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: _panelBorder, width: 0.8),
      ),
      // 封一个上限，免得在平板/横屏上被拉成一整条。
      // 窄屏不受影响：`ConstrainedBox` 只会**收紧**，不会突破父级给的上限，
      // 所以它仍然是「最多 150，不够就跟着缩」。
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 150),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: selected.id,
            isDense: true,
            // ⚠️ 这一行是**溢出标记的根因**，不是样式偏好，改动前先读完这段。
            //
            // AppBar 给标题区的宽度是有限的（它那边留了几个按钮见
            // `parent_app_bar.dart`，那里的数字就是按这里的需求定的）。
            // 而 `DropdownButton` 的 `isExpanded` 默认为 **false**，此时它
            // 内部那个 `Row(spaceBetween)` **不会**把内容包进 `Expanded`
            // （`dropdown.dart`：`if (widget.isExpanded) Expanded(...) else ...`），
            // 于是 `innerItemsWidget` 拿到的是**无界宽度**，我们给的
            // `Row(mainAxisSize.min)` 就按内容自然宽度撑开 —— 一旦超过
            // 可用宽度，溢出的是**它自己那个 Row**，报错指向
            // `DropdownButton`，看起来跟我们写的代码无关。
            //
            // 症状：孩子多于 1 个时，下拉控件右侧出现黄黑斜纹 +
            // 「OVERFLOWED BY n PIXELS」。实测（顶栏还留着 5 个按钮时）
            // 360dp 溢 51px、393dp 溢 18px、412dp 才刚好放得下。
            //
            // 打开它之后内容才拿到有界宽度，下面那个 `Flexible` 才有意义。
            isExpanded: true,
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: _accent,
              size: 17,
            ),
            // 菜单里也是浅底深字（原来是主色底 + 白字，一团蓝里分不清边界）。
            dropdownColor: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.md),
            style: const TextStyle(
              color: _ink,
              fontSize: AppType.bodySize,
              fontWeight: FontWeight.w700,
            ),
            selectedItemBuilder: (context) => students
                .map(
                  (child) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 小色块代替头像：14 号头像在 30dp 高的胶囊里会把它撑满，
                      // 一个 6dp 的方块已经够表达「这是一个身份」。
                      //
                      // ⚠️ 用**圆角方块而不是圆点**：`parent_app_bar_test.dart`
                      // 用「圆形 DecoratedBox」找未读红点，圆点会让那个判据
                      // 数到两个、直接变红 —— 而那条判据本身没有错。
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: _accent,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                      ),
                      const SizedBox(width: 6),
                      // 配合上面的 `isExpanded: true`：宽度不够时**缩名字**，
                      // 而不是让整行撑破。名字被省略总比出现一个看不懂的
                      // 斜纹标记好 —— 后者会让用户以为界面坏了。
                      Flexible(
                        child: Text(
                          child.name,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _ink,
                            fontSize: AppType.bodySize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
                .toList(),
            items: students
                .map(
                  (child) => DropdownMenuItem<String>(
                    value: child.id,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          child.id == selected.id
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          color: child.id == selected.id ? _accent : _muted,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            child.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _ink,
                              fontSize: AppType.bodySize,
                              fontWeight: child.id == selected.id
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
            onChanged: (id) {
              if (id != null && id != selectedId) onSelect(id);
            },
          ),
        ),
      ),
    );
  }
}
