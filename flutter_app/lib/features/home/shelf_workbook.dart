import 'package:flutter/material.dart';

import '../../widgets/book_paper.dart';
import 'room_object_route.dart';

Future<T?> showPaperIndex<T>(
  BuildContext context, {
  required String title,
  required List<({T value, String label})> entries,
}) async {
  final result = await showRoomObject(
    context,
    paper: true,
    builder: (context) => ShelfWorkbook(
      title: title,
      showBack: false,
      body: SingleChildScrollView(
        child: Column(
          children: [
            for (final entry in entries)
              ListTile(
                title: Text(entry.label),
                onTap: () => Navigator.of(context).pop(entry.value),
              ),
          ],
        ),
      ),
    ),
  );
  return result is T ? result : null;
}

/// A paper ledger shared by the shelf tools, index and records.
class ShelfWorkbook extends StatelessWidget {
  const ShelfWorkbook({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.leading,
    this.tabs,
    this.ruledGroups = false,
    this.showBack = true,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? tabs;
  final bool ruledGroups;
  final bool showBack;

  static const paperColor = Color(0xfff0e2c6);
  static const paperInk = Color(0xff3e2b20);
  static const paperGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xfff2e6cc), Color(0xffe3cfa8)],
  );

  static ThemeData paperTheme(BuildContext context) {
    final theme = Theme.of(context);
    final palette = ColorScheme.fromSeed(seedColor: const Color(0xff865a37));
    const squareButton = ButtonStyle(
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(3))),
      ),
    );
    return theme.copyWith(
      colorScheme: palette.copyWith(surface: paperColor, onSurface: paperInk),
      canvasColor: paperColor,
      dividerColor: const Color(0xffb39873),
      popupMenuTheme: const PopupMenuThemeData(
        color: paperColor,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(3))),
      ),
      iconTheme: const IconThemeData(color: paperInk),
      textTheme:
          theme.textTheme.apply(bodyColor: paperInk, displayColor: paperInk),
      filledButtonTheme: const FilledButtonThemeData(style: squareButton),
      outlinedButtonTheme: const OutlinedButtonThemeData(style: squareButton),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = paperTheme(context);
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: DecoratedBox(
          decoration: BookPaper.active(context)
              ? const BoxDecoration()
              : const BoxDecoration(
                  gradient: paperGradient,
                  boxShadow: [
                    BoxShadow(color: Color(0x661b1209), blurRadius: 14)
                  ],
                ),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 0),
                  child: Row(
                    children: [
                      if (leading case final leading?)
                        leading
                      else if (showBack && Navigator.canPop(context))
                        const BackButton(color: paperInk),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: paperInk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      ...actions,
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14),
                  child: Divider(height: 14),
                ),
                if (tabs case final tabs?) tabs,
                Expanded(
                  child: ruledGroups
                      ? BookPaper(frame: (body) => body, containDialogs: BookPaper.of(context)?.containDialogs ?? false, child: body)
                      : body,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
