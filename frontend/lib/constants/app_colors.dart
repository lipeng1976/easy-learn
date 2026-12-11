import 'package:flutter/material.dart';

class AppColors {
  static const primary = Color(0xFF4D7CFE);
  static const primaryDark = Color(0xFF2F5DEB);
  static const accent = Color(0xFF36CFC9);
  static const success = Color(0xFF34C759);
  static const warning = Color(0xFFFFB020);
  static const softWarning = Color(0xFFFFF3D6);
  static const danger = Color(0xFFED6A5A);
  static const background = Color(0xFFF5F7FF);
  static const card = Colors.white;
  static const text = Color(0xFF1F2937);
  static const textMuted = Color(0xFF6B7280);
  static const border = Color(0xFFE5E7EB);

  /// 计划页两个日常入口卡的边框色：朗读打卡 = 绿，听写 = 紫。
  ///
  /// 两块是同一类东西（今天要做的几分钟小事），但点进去是两条完全不同的
  /// 流程。之前都套默认灰边，只能靠读标题分辨；给各自一个固定色，
  /// 家长和孩子扫一眼就知道哪个是「读一段」，哪个是「听写」。
  static const readAloud = Color(0xFF34C759);
  static const dictation = Color(0xFF8E5BD4);
}
