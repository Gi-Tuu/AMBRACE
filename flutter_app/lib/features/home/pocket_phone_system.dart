import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

enum PocketApp {
  approvals(Icons.inbox_rounded, Color(0xffd69343)),
  moments(Icons.camera_rounded, Color(0xff40ad92)),
  sharing(Icons.devices_rounded, Color(0xff538cc9)),
  groups(Icons.forum_rounded, Color(0xff6a78c5)),
  shopping(Icons.shopping_bag_rounded, Color(0xffcb7652)),
  phone(Icons.call_rounded, Color(0xff459967));

  const PocketApp(this.icon, this.accent);

  final IconData icon;
  final Color accent;
}

class PocketPhoneSystem extends StatefulWidget {
  const PocketPhoneSystem({
    super.key,
    required this.navigator,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  static const screen = Color(0xff111718);
  static const chrome = Color(0xff182022);
  static const panel = Color(0xff222b2c);
  static const line = Color(0xff3c4747);
  static const ink = Color(0xffedf3fa);
  static const muted = Color(0xffb5c2d0);
  static const accent = Color(0xffa4dfce);

  static bool active(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PocketScope>() != null;

  static ThemeData theme(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
    ).copyWith(
      primary: accent,
      onPrimary: const Color(0xff14352d),
      primaryContainer: const Color(0xff294d45),
      onPrimaryContainer: const Color(0xffcaf2e7),
      secondaryContainer: const Color(0xff324154),
      onSecondaryContainer: ink,
      surface: screen,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainerLowest: screen,
      surfaceContainerLow: chrome,
      surfaceContainer: panel,
      surfaceContainerHigh: const Color(0xff2e3b4b),
      surfaceContainerHighest: const Color(0xff364456),
      outline: const Color(0xff7f91a4),
      outlineVariant: line,
    );
    final base = ThemeData(
      colorScheme: scheme,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      scaffoldBackgroundColor: screen,
      dividerColor: line,
      splashFactory: InkRipple.splashFactory,
    );
    return base.copyWith(
      listTileTheme: const ListTileThemeData(
        minVerticalPadding: 9, horizontalTitleGap: 12,
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
        titleTextStyle: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w500),
        subtitleTextStyle: TextStyle(color: muted, fontSize: 12, height: 1.35)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: panel, isDense: true,
        border: OutlineInputBorder(borderSide: BorderSide.none, borderRadius: BorderRadius.circular(14))),
      appBarTheme: const AppBarThemeData(
        backgroundColor: chrome,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 12,
        titleTextStyle: TextStyle(
          color: ink,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -.3,
        ),
        shape: Border(bottom: BorderSide(color: line)),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: panel,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
      ),
      cardTheme: CardThemeData(
        color: panel,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: panel,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: panel,
        modalBackgroundColor: panel,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
    );
  }

  @override
  State<PocketPhoneSystem> createState() => _PocketPhoneSystemState();
}

class _PocketPhoneSystemState extends State<PocketPhoneSystem> {
  bool _canBack = false;

  void _goHome() {
    final navigator = widget.navigator.currentState;
    if (navigator == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    navigator.popUntil((route) {
      if (route.isFirst) return true;
      if (route.popDisposition != RoutePopDisposition.doNotPop) return false;
      // A form with a discard guard must get the same back request as Android.
      unawaited(navigator.maybePop());
      return true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _PocketScope(
      child: Theme(
        data: PocketPhoneSystem.theme(context),
        child: Material(
          color: PocketPhoneSystem.chrome,
          child: SafeArea(
            child: Column(
              children: [
                const _PocketStatusBar(),
                Expanded(
                  child: NotificationListener<NavigationNotification>(
                    onNotification: (event) {
                      final canBack =
                          widget.navigator.currentState?.canPop() ?? false;
                      if (_canBack != canBack) {
                        setState(() => _canBack = canBack);
                      }
                      return false;
                    },
                    child: ScaffoldMessenger(child: widget.child),
                  ),
                ),
                SizedBox(
                  height: 40,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_canBack)
                        Align(alignment: AlignmentDirectional.centerStart,
                          child: IconButton(tooltip: l10n.back,
                            icon: const BackButtonIcon(), iconSize: 18,
                            onPressed: () => widget.navigator.currentState?.maybePop())),
                      Center(
                        child: Tooltip(
                          message: l10n.pocketPhoneHome,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onVerticalDragEnd: (e) { if (_canBack && (e.primaryVelocity ?? 0) < -120) _goHome(); },
                            onTap: _canBack ? _goHome : null,
                            child: SizedBox(
                              width: 108,
                              height: 40,
                              child: Center(
                                child: Container(
                                  width: 90,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: _canBack
                                        ? PocketPhoneSystem.ink
                                        : PocketPhoneSystem.muted,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PocketScope extends InheritedWidget {
  const _PocketScope({required super.child});

  @override
  bool updateShouldNotify(_PocketScope oldWidget) => false;
}

class _PocketStatusBar extends StatefulWidget {
  const _PocketStatusBar();

  @override
  State<_PocketStatusBar> createState() => _PocketStatusBarState();
}

class _PocketStatusBarState extends State<_PocketStatusBar> {
  TimeOfDay _time = TimeOfDay.now();
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      final next = TimeOfDay.now();
      if (next != _time) setState(() => _time = next);
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 28,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15),
        child: Row(
          children: [
            Text(
              MaterialLocalizations.of(context).formatTimeOfDay(
                _time,
                alwaysUse24HourFormat: true,
              ),
              style: const TextStyle(
                color: PocketPhoneSystem.ink,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            const ExcludeSemantics(
              child: Row(
                children: [
                  Icon(Icons.signal_cellular_alt_rounded, size: 12),
                  SizedBox(width: 4),
                  Icon(Icons.wifi_rounded, size: 12),
                  SizedBox(width: 4),
                  Icon(Icons.battery_full_rounded, size: 14),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

AppBar pocketAppBar(String title, PocketApp app, {List<Widget>? actions}) {
  return pocketInnerAppBar(
    title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    glyph: PocketAppGlyph(app),
    actions: actions,
  );
}

AppBar pocketInnerAppBar({
  Widget? title,
  Widget? glyph,
  List<Widget>? actions,
  PreferredSizeWidget? bottom,
}) {
  return AppBar(
    primary: false,
    automaticallyImplyLeading: false,
    titleSpacing: 14,
    toolbarHeight: 48,
    title: glyph == null || title == null
        ? title
        : Row(
            children: [glyph, const SizedBox(width: 8), Flexible(child: title)],
          ),
    actions: actions,
    bottom: bottom,
  );
}

class PocketAppGlyph extends StatelessWidget {
  const PocketAppGlyph(this.app, {super.key});

  final PocketApp app;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: app.accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(app.icon, size: 17, color: app.accent),
    );
  }
}

class PocketEmpty extends StatelessWidget {
  const PocketEmpty({super.key, required this.app, required this.title});

  final PocketApp app;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(app.icon, size: 31, color: app.accent),
            const SizedBox(height: 10),
            Text(title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
