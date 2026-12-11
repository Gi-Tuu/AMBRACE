import 'package:flutter/material.dart';

/// Paper styling for descendants of the book's right-hand leaf.
class BookPaper extends InheritedWidget {
  const BookPaper({super.key, required this.frame, this.containDialogs = false, required super.child});

  final Widget Function(Widget) frame;
  final bool containDialogs;

  static BookPaper? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BookPaper>();

  static bool active(BuildContext context) => of(context) != null;

  @override
  bool updateShouldNotify(BookPaper oldWidget) => frame != oldWidget.frame || containDialogs != oldWidget.containDialogs;
}

/// An ink rule separates sections printed on the same sheet.
class BookPaperSection extends StatelessWidget {
  const BookPaperSection({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(vertical: 8),
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final section = Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: child,
    );
    return onTap == null ? section : InkWell(onTap: onTap, child: section);
  }
}
