import 'package:flutter/material.dart';

import '../features/home/pocket_phone_system.dart';
import '../features/home/room_object_route.dart';
import '../features/home/shelf_workbook.dart';
import '../l10n/app_localizations.dart';
import 'book_paper.dart';

Future<T?> showSceneDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool? useRootNavigator,
}) async {
  final insidePhone = PocketPhoneSystem.active(context);
  final theme = insidePhone
      ? PocketPhoneSystem.theme(context)
      : ShelfWorkbook.paperTheme(context);
  ModalRoute<T>? route;

  void dismiss() {
    final current = route;
    if (barrierDismissible && current != null && current.isCurrent) {
      current.navigator?.maybePop();
    }
  }

  RoomCardGate.pushDismisser(dismiss);
  try {
    return await showDialog<T>(
      context: context,
      useRootNavigator: useRootNavigator ?? (!insidePhone && !(BookPaper.of(context)?.containDialogs ?? false)),
      barrierColor:
          insidePhone ? const Color(0x88121720) : const Color(0x66412e20),
      barrierDismissible: barrierDismissible,
      builder: (context) {
        route = ModalRoute.of<T>(context);
        return Theme(
          data: theme,
          child: _SceneDialogScope(
            phone: insidePhone,
            child: Builder(
              builder: insidePhone
                  ? builder
                  : (context) => BookPaper(
                        frame: (body) => body,
                        child: Builder(builder: builder),
                      ),
            ),
          ),
        );
      },
    );
  } finally {
    RoomCardGate.removeDismisser(dismiss);
  }
}

Future<T?> showSceneSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) =>
    showSceneDialog<T>(
      context: context,
      builder: (context) => _SceneDialogSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _SheetGrip(),
            Flexible(child: Builder(builder: builder)),
          ],
        ),
      ),
    );

Future<TimeOfDay?> showSceneTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String? helpText,
}) =>
    showSceneDialog<TimeOfDay>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final phone = _SceneDialogScope.isPhone(context);
        return Theme(
          data: theme.copyWith(
            timePickerTheme: TimePickerThemeData(
              backgroundColor: colors.surface,
              dialBackgroundColor: colors.surfaceContainerHigh,
              hourMinuteColor: colors.surfaceContainerHighest,
              dayPeriodColor: colors.surfaceContainerHigh,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: theme.dividerColor),
                borderRadius: BorderRadius.circular(phone ? 16 : 3),
              ),
            ),
          ),
          child: TimePickerDialog(initialTime: initialTime, helpText: helpText),
        );
      },
    );

/// Confirmation and input cards use the material of the surface they came from.
class SceneDialog extends StatelessWidget {
  const SceneDialog({super.key, this.title, this.content, this.actions});

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return _SceneDialogSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title case final heading?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Semantics(
                header: true,
                child: DefaultTextStyle(
                  style: theme.textTheme.titleMedium!.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  child: heading,
                ),
              ),
            ),
          if (content case final body?) ...[
            if (title != null)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider(height: 1),
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: body,
              ),
            ),
          ],
          if (actions case final buttons? when buttons.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 9),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 6,
                overflowSpacing: 4,
                children: buttons,
              ),
            )
          else
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 10, bottom: 8),
                child: TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(l10n.done),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SceneDialogScope extends InheritedWidget {
  const _SceneDialogScope({required this.phone, required super.child});

  final bool phone;

  static bool isPhone(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SceneDialogScope>()?.phone ??
      PocketPhoneSystem.active(context);

  @override
  bool updateShouldNotify(_SceneDialogScope old) => old.phone != phone;
}

class _SceneDialogSurface extends StatelessWidget {
  const _SceneDialogSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final phone = _SceneDialogScope.isPhone(context);
    final theme = Theme.of(context);
    return Dialog(
      backgroundColor:
          phone ? PocketPhoneSystem.panel : ShelfWorkbook.paperColor,
      surfaceTintColor: Colors.transparent,
      insetPadding:
          EdgeInsets.symmetric(horizontal: phone ? 10 : 18, vertical: 14),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(phone ? 16 : 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: phone ? 360 : 460, maxHeight: 720),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: phone ? null : ShelfWorkbook.paperGradient,
          ),
          child: child,
        ),
      ),
    );
  }
}

class _SheetGrip extends StatefulWidget {
  const _SheetGrip();

  @override
  State<_SheetGrip> createState() => _SheetGripState();
}

class _SheetGripState extends State<_SheetGrip> {
  double _travel = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Semantics(
      label: l10n.close,
      onTap: () => Navigator.of(context).maybePop(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).maybePop(),
        onVerticalDragStart: (_) => _travel = 0,
        onVerticalDragUpdate: (details) => _travel += details.primaryDelta ?? 0,
        onVerticalDragEnd: (details) {
          if (_travel > 28 || (details.primaryVelocity ?? 0) > 350) {
            Navigator.of(context).maybePop();
          }
        },
        child: SizedBox(
          width: double.infinity,
          height: 24,
          child: Center(
            child: Container(
                width: 32, height: 2, color: Theme.of(context).dividerColor),
          ),
        ),
      ),
    );
  }
}
