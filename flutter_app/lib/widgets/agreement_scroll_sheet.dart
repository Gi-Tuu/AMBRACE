import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../features/home/letter_cassette_controls.dart';
import '../features/home/room_object_route.dart';
import '../providers/settings_provider.dart';

/// 用户协议卷轴：3D 场景在屏幕上方把卷轴展开成一张竖直的纸，
/// 本卡片只把协议文字贴到这张纸上。点纸外或系统返回，先把纸卷回去再关闭。
///
/// 要用 `showRoomObject(handset: false)` 打开：卡片直接挂在弹出路由上，
/// 下面的 [PopScope] 才拦得住系统返回。
class AgreementScrollSheet extends StatefulWidget {
  const AgreementScrollSheet({
    super.key,
    required this.scrollScene,
    required this.paperRect,
    required this.onDismiss,
  });

  final AgreementScrollScene scrollScene;
  final ValueNotifier<Rect?> paperRect;
  final VoidCallback onDismiss;

  @override
  State<AgreementScrollSheet> createState() => _AgreementScrollSheetState();
}

class _AgreementScrollSheetState extends State<AgreementScrollSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _open = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    reverseDuration: const Duration(milliseconds: 420),
  );
  // 展开先快后慢；卷起同样一开始就动，跟手。
  late final Animation<double> _unroll = CurvedAnimation(
    parent: _open,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  bool _closing = false;

  bool get _still =>
      context.read<SettingsProvider>().reduceMotion ||
      MediaQuery.disableAnimationsOf(context);

  // 场景侧兜底（点纸外被房间截走时）也走「先把纸卷回去再关卡片」：
  // 把自己的关闭动作叠到 RoomCardGate 最上面，dismissTop 先命中它。
  late final VoidCallback _softDismiss = _close;

  @override
  void initState() {
    super.initState();
    _open.addListener(_project);
    RoomCardGate.pushDismisser(_softDismiss);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_still) {
        _open.value = 1;
      } else {
        _open.forward();
      }
      _project();
    });
  }

  @override
  void dispose() {
    RoomCardGate.removeDismisser(_softDismiss);
    _open.removeListener(_project);
    _open.dispose();
    widget.scrollScene.call(null);
    super.dispose();
  }

  void _project() {
    if (!mounted) return;
    final s = MediaQuery.sizeOf(context);
    widget.scrollScene.call((
      center: Offset(s.width / 2, s.height * 0.42),
      width: s.width * 0.82,
      height: s.height * 0.66,
      open: _unroll.value,
    ));
  }

  /// 卷起到底才真正关卡片；减少动效时直接关。
  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    if (!_still) {
      try {
        await _open.reverse().orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (mounted) widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final paperHeight = MediaQuery.sizeOf(context).height * 0.66;
    final sections = <(String, String)>[
      (l10n.agreeSection1Title, l10n.agreeSection1Body),
      (l10n.agreeSection2Title, l10n.agreeSection2Body),
      (l10n.agreeSection3Title, l10n.agreeSection3Body),
      (l10n.agreeSection4Title, l10n.agreeSection4Body),
      (l10n.agreeSection5Title, l10n.agreeSection5Body),
      (l10n.agreeSection6Title, l10n.agreeSection6Body),
      (l10n.agreeSection7Title, l10n.agreeSection7Body),
      (l10n.agreeSection8Title, l10n.agreeSection8Body),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      // 透明 Material 只提供默认文字样式：没有它，文字会落到 MaterialApp 的
      // 兜底样式（等宽粗体＋黄色双下划线）。
      child: Material(
        type: MaterialType.transparency,
        child: Stack(children: [
          Positioned.fill(child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _close,
          )),
          ValueListenableBuilder<Rect?>(
            valueListenable: widget.paperRect,
            builder: (context, rect, _) {
              if (rect == null) return const SizedBox.shrink();
              // 文字按展开后的整张纸排版，只露出两根卷轴之间那一段（rect）：
              // 展开、卷起时字留在原处，像印在纸上，不跟着卷轴滑动。
              return Positioned.fromRect(
                rect: Rect.fromCenter(
                    center: rect.center, width: rect.width, height: paperHeight),
                child: ClipRect(clipper: _BandClipper(rect.height), child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
                  children: [
                    Text(l10n.agreeTitle, style: const TextStyle(
                      fontFamily: 'Georgia', fontSize: 20, fontWeight: FontWeight.w600,
                      color: Color(0xff3a2819))),
                    const SizedBox(height: 12),
                    for (final (title, body) in sections) ...[
                      Text(title, style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600,
                        color: Color(0xff4b3122))),
                      const SizedBox(height: 5),
                      Text(body, style: const TextStyle(
                        fontSize: 13, height: 1.55, color: Color(0xff4b3122))),
                      const SizedBox(height: 14),
                    ],
                  ],
                )),
              );
            },
          ),
        ]),
      ),
    );
  }
}

/// 只留中间一条高 [height] 的横带，其余裁掉；带外的点击也落到下层关闭手势。
class _BandClipper extends CustomClipper<Rect> {
  const _BandClipper(this.height);

  final double height;

  @override
  Rect getClip(Size size) => Rect.fromCenter(
      center: size.center(Offset.zero), width: size.width, height: height);

  @override
  bool shouldReclip(_BandClipper oldClipper) => oldClipper.height != height;
}
