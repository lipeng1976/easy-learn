import 'package:flutter/material.dart';

import 'tokens.dart';

/// 显式主题 —— 取代 `ColorScheme.fromSeed`（自动派生色会让色值有两个答案）。
///
/// 规格 §01：色值只有一个出处，品牌色只做图形，文字色走 AA 达标档。
/// 新增页面不要自己写 `Color()` / `fontSize:`；拿这里的 ThemeData 默认值。
class AppTheme {
  const AppTheme._();

  static ThemeData get light => ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AppPalette.background,
        colorScheme: const ColorScheme(
          brightness: Brightness.light,
          primary: AppPalette.primary600, // 文字级 AA
          onPrimary: Colors.white,
          secondary: AppPalette.primary500, // 图形 / 选中
          onSecondary: Colors.white,
          surface: AppPalette.card,
          onSurface: AppPalette.text,
          error: AppPalette.dangerText,
          onError: Colors.white,
          surfaceTint: Colors.transparent,
        ),
        textTheme: const TextTheme(
          bodySmall: AppType.caption,
          labelSmall: AppType.label,
          bodyMedium: AppType.body,
          labelLarge: AppType.bodyStrong,
          titleMedium: AppType.title,
          headlineSmall: AppType.headline,
          displaySmall: AppType.display,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppPalette.card,
          foregroundColor: AppPalette.text,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: AppType.bodyStrong,
        ),
        cardTheme: CardThemeData(
          color: AppPalette.card,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            side: const BorderSide(color: AppPalette.border),
          ),
        ),
        dividerColor: AppPalette.divider,
        dividerTheme: const DividerThemeData(
          color: AppPalette.divider,
          space: 1,
          thickness: 1,
        ),
      );

  /// 暗色主题：规格原型的 `--p-bg` / `--p-panel` 值，不另造色板。
  static ThemeData get dark => ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0B0F14),
        colorScheme: const ColorScheme(
          brightness: Brightness.dark,
          primary: AppPalette.primary300,
          onPrimary: Color(0xFF0B0F14),
          secondary: AppPalette.primary500,
          onSecondary: Colors.white,
          surface: Color(0xFF1A1D26),
          onSurface: Color(0xFFF5F7FF),
          error: Color(0xFFFF9A8E),
          onError: Color(0xFF0B0F14),
          surfaceTint: Colors.transparent,
        ),
        textTheme: const TextTheme(
          bodySmall: AppType.caption,
          labelSmall: AppType.label,
          bodyMedium: AppType.body,
          labelLarge: AppType.bodyStrong,
          titleMedium: AppType.title,
          headlineSmall: AppType.headline,
          displaySmall: AppType.display,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1A1D26),
          foregroundColor: Color(0xFFF5F7FF),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: AppType.bodyStrong,
        ),
        dividerColor: const Color(0xFF2F3542),
      );
}
