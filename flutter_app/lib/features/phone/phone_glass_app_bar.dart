import 'package:flutter/material.dart';

import '../home/pocket_phone_system.dart';
import '../../theme/aurora_tokens.dart';

AppBar phoneGlassAppBar(
  BuildContext context, {
  required IconData glyph,
  Widget? title,
  List<Widget> actions = const [],
  PreferredSizeWidget? bottom,
}) {
  if (PocketPhoneSystem.active(context)) {
    return pocketInnerAppBar(
      title: title,
      glyph: Icon(glyph, size: 18, color: PocketPhoneSystem.accent),
      actions: actions,
      bottom: bottom,
    );
  }
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return AppBar(
    backgroundColor: isDark
        ? Colors.black.withValues(alpha: 0.30)
        : Colors.white.withValues(alpha: 0.55),
    elevation: 0,
    scrolledUnderElevation: 0,
    surfaceTintColor: Colors.transparent,
    shape: Border(
      bottom: BorderSide(
        color: isDark
            ? Colors.white.withValues(alpha: AppGlass.borderAlpha)
            : Colors.black.withValues(alpha: AppGlass.borderAlpha),
        width: 0.5,
      ),
    ),
    title: title,
    actions: actions,
    bottom: bottom,
  );
}
