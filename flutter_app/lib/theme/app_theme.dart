import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'app_theme_colors.dart';
import 'tokens.dart';

/// The original AMBRACE theme, with system, light and dark brightness modes.
class AppTheme {
  AppTheme._();

  static ThemeData build({required Brightness brightness}) {
    final isDark = brightness == Brightness.dark;
    final seed = Colors.blue;
    final base = ThemeData(
      colorSchemeSeed: seed,
      useMaterial3: true,
      brightness: brightness,
    );
    final theme = base.copyWith(
      scaffoldBackgroundColor: isDark ? AppColors.bgDark : AppColors.bgLight,
      canvasColor: isDark ? AppColors.bgDark : AppColors.bgLight,
      dividerColor: isDark ? AppColors.dividerDark : AppColors.dividerLight,
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark ? AppColors.cardDark : AppColors.cardLight,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: isDark ? AppColors.bgDark : AppColors.bgLight,
        foregroundColor: isDark ? Colors.white : AppColors.textPrimary,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white : AppColors.textPrimary,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isDark ? AppColors.cardDark : AppColors.cardLight,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        height: 64,
      ),
      switchTheme: SwitchThemeData(
        trackOutlineWidth: const WidgetStatePropertyAll(0),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? null
              : AppColors.surfaceAlt,
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );

    TextStyle? heading(TextStyle? style) => style?.copyWith(
          fontFamily: 'HouseScript',
          fontFamilyFallback: ['HouseDisplayHan', ...?style.fontFamilyFallback],
          letterSpacing: 0,
        );
    TextTheme display(TextTheme text) => text.copyWith(
          displayLarge: heading(text.displayLarge),
          displayMedium: heading(text.displayMedium),
          displaySmall: heading(text.displaySmall),
          headlineLarge: heading(text.headlineLarge),
          headlineMedium: heading(text.headlineMedium),
          headlineSmall: heading(text.headlineSmall),
          titleLarge: heading(text.titleLarge),
        );

    return theme.copyWith(
      textTheme: display(theme.textTheme.apply(
        fontFamilyFallback: kIsWeb ? const ['HouseCJK'] : null,
      )),
      primaryTextTheme: display(theme.primaryTextTheme.apply(
        fontFamilyFallback: kIsWeb ? const ['HouseCJK'] : null,
      )),
      extensions: [
        AppThemeColors(
          bubbleUser: seed,
          bubbleAi: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
          bubbleUserText: Colors.white,
          bubbleAiText: isDark ? Colors.white : AppColors.textPrimary,
          quoteBarBg:
              isDark ? const Color(0xFF2C2C2E) : const Color(0xFFECECEF),
          inputBarBg: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        ),
      ],
    );
  }

  /// 0=follow system, 1=light, 2=dark.
  static ThemeMode modeFromIndex(int index) => switch (index) {
        1 => ThemeMode.light,
        2 => ThemeMode.dark,
        _ => ThemeMode.system,
      };
}
