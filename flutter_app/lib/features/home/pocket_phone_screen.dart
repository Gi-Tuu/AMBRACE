import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/settings_provider.dart';
import '../settings/douyin_approvals_screen.dart';

/// 小手机主屏（2026-12-01 重做）：效仿当代手机_home_——状态栏、大时钟、
/// 应用图标网格、玻璃widget、手势条；入场 stagger 动画尊重减少动效。
/// 为未来虚拟手机预留：widget 位即通知/服务卡片槽，图标表即应用注册表。
class PocketPhoneScreen extends StatefulWidget {
  const PocketPhoneScreen({
    super.key,
    required this.onApproval,
    required this.onShared,
    required this.onMoments,
    required this.onGroups,
    required this.onPhone,
  });

  final VoidCallback onApproval, onMoments, onGroups, onShared, onPhone;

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

  /// 分段入场：0 状态栏/时钟、1 图标、2 widget、3 手势条。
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
    return Scaffold(
      backgroundColor: const Color(0xff161b24),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 壁纸：程序化渐变＋两团柔光（零贴图资产）。
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xff1b2430),
                  Color(0xff232a36),
                  Color(0xff2b2330),
                ],
              ),
            ),
            child: SizedBox.expand(),
          ),
          Positioned(
            top: -90,
            left: -70,
            child: Container(
              width: 260,
              height: 260,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [Color(0x4059c2b0), Color(0x0059c2b0)],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -110,
            right: -80,
            child: Container(
              width: 300,
              height: 300,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [Color(0x33d8a05c), Color(0x00d8a05c)],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stage(
                  0,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                    child: Row(
                      children: [
                        Text(
                          '$hh:$mm',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        const Spacer(),
                        const Icon(Icons.signal_cellular_alt_rounded,
                            size: 14, color: Colors.white70),
                        const SizedBox(width: 5),
                        const Icon(Icons.wifi_rounded,
                            size: 14, color: Colors.white70),
                        const SizedBox(width: 5),
                        const Icon(Icons.battery_full_rounded,
                            size: 16, color: Colors.white70),
                      ],
                    ),
                  ),
                ),
                _stage(
                  0,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 26, 22, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$hh:$mm',
                          style: const TextStyle(
                            fontSize: 46,
                            fontWeight: FontWeight.w200,
                            height: 1,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          local.formatMediumDate(_now),
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _stage(
                  1,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 30, 18, 0),
                    child: LayoutBuilder(builder: (context, bounds) {
                      final s = (bounds.maxWidth / 5 - 8).clamp(0.0, 58.0);
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _AppIcon(
                            size: s,
                            icon: Icons.fact_check_outlined,
                            label: l10n.dyApprovalsTitle,
                            color: const Color(0xfff2b25c),
                            onTap: widget.onApproval,
                            badge: DouyinApprovalBadge.count,
                          ),
                          _AppIcon(
                            size: s,
                            icon: Icons.photo_library_outlined,
                            label: l10n.tabMoments,
                            color: const Color(0xff7fb069),
                            onTap: widget.onMoments,
                          ),
                          _AppIcon(
                            size: s,
                            icon: Icons.screen_share_outlined,
                            label: l10n.roomSharedScreen,
                            color: const Color(0xff6ea8dc),
                            onTap: widget.onShared,
                          ),
                          _AppIcon(
                            size: s,
                            icon: Icons.forum_outlined,
                            label: l10n.groupTitle,
                            color: const Color(0xffb08fd8),
                            onTap: widget.onGroups,
                          ),
                          _AppIcon(
                            size: s, icon: Icons.phone_outlined,
                            label: l10n.letterPhone,
                            color: const Color(0xff81ad80), onTap: widget.onPhone,
                          ),
                        ],
                      );
                    }),
                  ),
                ),
                _stage(
                  2,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 26, 18, 0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0x1affffff),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: const Color(0x24ffffff)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.smartphone_rounded,
                                size: 26, color: Colors.white70),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.virtualPhone,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    l10n.virtualPhoneDesc,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      height: 1.35,
                                      color: Colors.white60,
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
                ),
                const Spacer(),
                _stage(
                  3,
                  Column(
                    children: [
                      Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white38,
                        ),
                      ),
                      const SizedBox(height: 10),
                      // 手势条：当代手机_home_指示条。
                      Container(
                        width: 108,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: Colors.white38,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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
      width: widget.size + 8,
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
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(button: true, label: widget.label, child: tile);
  }
}