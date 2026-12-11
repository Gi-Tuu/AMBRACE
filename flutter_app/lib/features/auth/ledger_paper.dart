import 'package:flutter/material.dart';

/// Printed captions, writing ink and the small vermilion confirmation seal.
ThemeData ledgerPaperTheme() {
  const ink = Color(0xff303932);
  const pencil = Color(0xff625b4e);
  const blue = Color(0xff304e61);
  const red = Color(0xff873f31);
  const rule = Color(0xff968a74);
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'serif',
    fontFamilyFallback: const ['Songti SC', 'SimSun', 'Noto Serif CJK SC'],
    colorScheme: ColorScheme.fromSeed(seedColor: ink).copyWith(
      primary: blue,
      onSurface: ink,
      onSurfaceVariant: pencil,
    ),
  );
  final note = TextButton.styleFrom(
    foregroundColor: blue,
    textStyle: base.textTheme.labelLarge?.copyWith(
        decoration: TextDecoration.underline,
        decorationColor: blue,
        decorationStyle: TextDecorationStyle.dotted,
        letterSpacing: .6),
    padding: const EdgeInsets.symmetric(horizontal: 8),
  );
  return base.copyWith(
    dividerColor: rule.withValues(alpha: .65),
    dividerTheme:
        DividerThemeData(color: rule.withValues(alpha: .65), thickness: .7),
    textTheme: base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
          color: ink,
          fontSize: 25,
          letterSpacing: 1.6,
          fontWeight: FontWeight.w600),
      titleMedium:
          base.textTheme.titleMedium?.copyWith(color: blue, fontSize: 18),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: false,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      labelStyle: TextStyle(color: pencil, letterSpacing: 1),
      floatingLabelStyle:
          TextStyle(color: pencil, fontSize: 16, letterSpacing: 1),
      contentPadding: EdgeInsets.fromLTRB(1, 10, 1, 6),
      enabledBorder:
          UnderlineInputBorder(borderSide: BorderSide(color: rule, width: .7)),
      focusedBorder:
          UnderlineInputBorder(borderSide: BorderSide(color: blue, width: 1.2)),
    ),
    textButtonTheme: TextButtonThemeData(style: note),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            note.copyWith(side: const WidgetStatePropertyAll(BorderSide.none))),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
      foregroundColor: red,
      backgroundColor: Colors.transparent,
      disabledBackgroundColor: Colors.transparent,
      side: const BorderSide(color: red, width: 1.25),
      shape: const BeveledRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(2))),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      minimumSize: const Size(0, 34),
      textStyle: base.textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 1),
    )),
  );
}

class LedgerHeading extends StatelessWidget {
  const LedgerHeading(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date =
        MaterialLocalizations.of(context).formatMediumDate(DateTime.now());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(date,
          textAlign: TextAlign.end,
          style: theme.textTheme.labelSmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(child: Text(title, style: theme.textTheme.headlineSmall)),
        if (trailing != null) trailing!,
      ]),
      const SizedBox(height: 7),
      const Divider(height: 2, thickness: 1.4),
      const Divider(height: 5, thickness: .5),
      const SizedBox(height: 8),
    ]);
  }
}

/// A pen tick beside the chosen entry leaves the underlying stock exposed.
class LedgerChoice extends StatelessWidget {
  const LedgerChoice(this.label,
      {super.key, required this.selected, this.onPressed});
  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
      selected: selected,
      child: TextButton(
          onPressed: onPressed,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
                width: 15,
                child: selected ? const Icon(Icons.check, size: 15) : null),
            Flexible(child: Text(label)),
          ])));
}
