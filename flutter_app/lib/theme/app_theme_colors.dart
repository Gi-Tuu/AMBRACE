import 'package:flutter/material.dart';

/// Semantic colors used by chat UI under the original light/dark theme.
class AppThemeColors extends ThemeExtension<AppThemeColors> {
  const AppThemeColors({
    this.bubbleUser,
    this.bubbleAi,
    this.bubbleUserText,
    this.bubbleAiText,
    this.quoteBarBg,
    this.inputBarBg,
  });

  final Color? bubbleUser;
  final Color? bubbleAi;
  final Color? bubbleUserText;
  final Color? bubbleAiText;
  final Color? quoteBarBg;
  final Color? inputBarBg;

  @override
  AppThemeColors copyWith({
    Color? bubbleUser,
    Color? bubbleAi,
    Color? bubbleUserText,
    Color? bubbleAiText,
    Color? quoteBarBg,
    Color? inputBarBg,
  }) =>
      AppThemeColors(
        bubbleUser: bubbleUser ?? this.bubbleUser,
        bubbleAi: bubbleAi ?? this.bubbleAi,
        bubbleUserText: bubbleUserText ?? this.bubbleUserText,
        bubbleAiText: bubbleAiText ?? this.bubbleAiText,
        quoteBarBg: quoteBarBg ?? this.quoteBarBg,
        inputBarBg: inputBarBg ?? this.inputBarBg,
      );

  @override
  AppThemeColors lerp(ThemeExtension<AppThemeColors>? other, double t) {
    if (other is! AppThemeColors) return this;
    return AppThemeColors(
      bubbleUser: Color.lerp(bubbleUser, other.bubbleUser, t),
      bubbleAi: Color.lerp(bubbleAi, other.bubbleAi, t),
      bubbleUserText: Color.lerp(bubbleUserText, other.bubbleUserText, t),
      bubbleAiText: Color.lerp(bubbleAiText, other.bubbleAiText, t),
      quoteBarBg: Color.lerp(quoteBarBg, other.quoteBarBg, t),
      inputBarBg: Color.lerp(inputBarBg, other.inputBarBg, t),
    );
  }
}
