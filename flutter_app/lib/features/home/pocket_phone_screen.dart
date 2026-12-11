import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/settings_provider.dart';
import '../settings/douyin_approvals_screen.dart';
import 'pocket_phone_system.dart';
import 'pocket_shopping.dart';

/// 主屏与底部常用应用共用同一台手机的导航栈。
class PocketPhoneScreen extends StatefulWidget {
  const PocketPhoneScreen({
    super.key,
    required this.onApproval,
    required this.onShared,
    required this.onMoments,
    required this.onGroups,
    required this.onPhone,
    this.startOnPhone = false,
  });

  final VoidCallback onApproval, onMoments, onGroups, onShared, onPhone;
  final bool startOnPhone;

  @override
  State<PocketPhoneScreen> createState() => _PocketPhoneScreenState();
}

class _PocketPhoneScreenState extends State<PocketPhoneScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  Timer? _clock;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    if (widget.startOnPhone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onPhone();
      });
    }
    _clock = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = context.read<SettingsProvider>().reduceMotion ||
        MediaQuery.disableAnimationsOf(context);
    if (still) {
      _enter.value = 1;
    } else if (!_enter.isAnimating && _enter.value == 0) {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _enter.dispose();
    super.dispose();
  }

  /// 日期时钟、桌面和常用应用依次出现。
  Widget _stage(int i, Widget child) {
    final t = CurvedAnimation(
      parent: _enter,
      curve: Interval(0.12 * i, 0.55 + 0.12 * i, curve: Curves.easeOutCubic),
    );
    return FadeTransition(
      opacity: t,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.06),
          end: Offset.zero,
        ).animate(t),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final local = MaterialLocalizations.of(context);
    final hh = _now.hour.toString().padLeft(2, '0');
    final mm = _now.minute.toString().padLeft(2, '0');
    final apps = <(PocketApp, String, VoidCallback)>[
      (PocketApp.approvals, l10n.dyApprovalsTitle, widget.onApproval),
      (PocketApp.sharing, l10n.roomSharedScreen, widget.onShared),
      (PocketApp.shopping, l10n.kitchenShopping, () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PocketShopping()))),
      (PocketApp.phone, l10n.letterPhone, widget.onPhone),
      (PocketApp.groups, l10n.groupTitle, widget.onGroups),
      (PocketApp.moments, l10n.tabMoments, widget.onMoments),
    ];
    return Scaffold(body: Stack(fit: StackFit.expand, children: [
      Image.asset('assets/window_home/garden.webp', fit: BoxFit.cover,
          alignment: const Alignment(-.35, 0), excludeFromSemantics: true),
      const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Color(0xaa102627), Color(0x39142629), Color(0xc91a302f)],
        stops: [0,.48,1],
      ))),
      LayoutBuilder(builder: (context, bounds) {
        final size = ((bounds.maxWidth - 66) / 3 - 8).clamp(28.0, 52.0);
        Widget row(int start) => Row(mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [for(final entry in apps.skip(start).take(3))
            _AppIcon(size: size, icon: entry.$1.icon, label: entry.$2,
                color: entry.$1.accent, onTap: entry.$3,
                badge: entry.$1 == PocketApp.approvals ? DouyinApprovalBadge.count : null)]);
        return SingleChildScrollView(child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: bounds.maxHeight),
          child: IntrinsicHeight(child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 12, 10),
            child: Column(children: [
              _stage(0, Column(children: [
                Text(local.formatFullDate(_now), textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500)),
                FittedBox(fit: BoxFit.scaleDown, child: Text('$hh:$mm', style: const TextStyle(
                  color: Colors.white, fontSize: 61, height: 1.13, letterSpacing: -3, fontWeight: FontWeight.w300))),
              ])),
              const SizedBox(height: 26),
              _stage(1,row(0)),
              const Spacer(),
              const SizedBox(height: 22),
              _stage(2, DecoratedBox(decoration: BoxDecoration(
                color: const Color(0x99435450),
                border: Border.all(color: const Color(0x55ffffff),width:.7),
                borderRadius: BorderRadius.circular(26)),
                child: Padding(padding: const EdgeInsets.symmetric(vertical:10),child: row(3)))),
            ]),
          )),
        ));
      }),
    ]));
  }
}

/// 应用图标：渐变圆角方块＋按压缩放反馈＋可选红点计数。
class _AppIcon extends StatefulWidget {
  const _AppIcon({
    required this.size,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.badge,
  });

  final double size;
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final ValueNotifier<int>? badge;

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final tile = SizedBox(
      width: widget.size + 16,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.9 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: widget.size,
                    height: widget.size,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          widget.color,
                          Color.lerp(widget.color, const Color(0xff20242c), .38)!,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x59000000),
                          blurRadius: 10,
                          offset: Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Icon(widget.icon,
                        size: widget.size * 0.46, color: Colors.white),
                  ),
                  if (widget.badge != null)
                    ValueListenableBuilder<int>(
                      valueListenable: widget.badge!,
                      builder: (context, count, _) => count <= 0
                          ? const SizedBox.shrink()
                          : Positioned(
                              right: -5,
                              top: -5,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 2),
                                constraints: const BoxConstraints(
                                    minWidth: 18, minHeight: 18),
                                decoration: BoxDecoration(
                                  color: const Color(0xffe5484d),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                      color: const Color(0xff161b24),
                                      width: 1.5),
                                ),
                                child: Text(
                                  count > 99 ? '99+' : '$count',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    height: 1.1,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                widget.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10, height: 1.1, color: Colors.white, shadows: [Shadow(blurRadius: 4, color: Colors.black87)]),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(button: true, label: widget.label, child: tile);
  }
}