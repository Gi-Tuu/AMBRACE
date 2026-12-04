import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_exception.dart';
import '../chat/letter_writing_model.dart';
import 'character_edit_screen.dart';
import 'package:provider/provider.dart';

const _paper = Color(0xffeedfc1);
const _ink = Color(0xff4b3122);

Duration _paperMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
            (context.read<SettingsProvider?>()?.reduceMotion ?? false)
        ? Duration.zero
        : const Duration(milliseconds: 440);

class FriendPaperProp extends StatelessWidget {
  const FriendPaperProp({
    super.key,
    required this.label,
    required this.onTap,
    required this.crane,
    this.drawFallback = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool crane;
  final bool drawFallback;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Tooltip(
      message: label.isEmpty ? l10n.editFriend : label,
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: drawFallback
              ? CustomPaint(
                  painter: crane ? const _CranePainter(0) : const _ScissorsPainter(),
                )
              : const SizedBox.expand(),
        ),
      ),
    );
  }
}

Future<T?> _showPaperAction<T>(
  BuildContext context, {
  required Color shade,
  required Widget Function(Animation<double>) child,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final view = navigator.overlay?.context.findRenderObject();
  final source = context.findRenderObject();
  final face =
      view is RenderBox && view.hasSize && source is RenderBox && source.hasSize
          ? source.localToGlobal(Offset.zero, ancestor: view) & source.size
          : null;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: shade,
    transitionDuration: _paperMotion(context),
    pageBuilder: (_, animation, __) {
      final content = child(animation);
      if (face == null) return content;
      return Stack(
        children: [Positioned.fromRect(rect: face, child: content)],
      );
    },
  );
}

Future<AICharacter?> openFriendPaperEdit(
  BuildContext context,
  AICharacter character,
) {
  final l10n = AppLocalizations.of(context)!;
  return _showPaperAction<AICharacter>(
    context,
    shade: const Color(0x6620140b),
    child: (animation) => _FriendPaperEditor(
      character: character,
      saveLabel: l10n.save,
      unfold: animation,
    ),
  );
}

class _FriendPaperEditor extends StatefulWidget {
  const _FriendPaperEditor({
    required this.character,
    required this.saveLabel,
    required this.unfold,
  });

  final AICharacter character;
  final String saveLabel;
  final Animation<double> unfold;

  @override
  State<_FriendPaperEditor> createState() => _FriendPaperEditorState();
}

class _FriendPaperEditorState extends State<_FriendPaperEditor> {
  final _form = GlobalKey<CharacterEditScreenState>();
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final profile = await _form.currentState?.saveLetterEdit();
    if (!mounted) return;
    if (profile != null && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(profile);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopScope(
      canPop: !_saving,
      child: LayoutBuilder(
        builder: (context, box) {
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          final width = math.min(box.maxWidth, 460.0);
          final height = math.min(box.maxHeight * .85,
              math.max(96.0, box.maxHeight - keyboard - 25));
          return Padding(
            padding: EdgeInsets.only(
                bottom: math.min(keyboard, math.max(0.0, box.maxHeight - 115))),
            child: Center(
              child: SizedBox(
                width: width * .94,
                height: height,
                child: AnimatedBuilder(
                  animation: widget.unfold,
                  builder: (context, child) {
                    final t =
                        Curves.easeInOutCubic.transform(widget.unfold.value);
                    final formT = ((t - .36) / .64).clamp(0.0, 1.0);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (t < .80)
                          Positioned(
                            right: (width * .38) * t - width * .11,
                            bottom: height * .57 * t,
                            width: 70 + 45 * t,
                            height: 62 + 32 * t,
                            child: Opacity(
                              opacity: (1 - t * .72),
                              child: CustomPaint(painter: _CranePainter(t)),
                            ),
                          ),
                        if (formT > 0)
                          Positioned.fill(
                            child: Transform(
                              alignment: Alignment.bottomRight,
                              transform: Matrix4.identity()
                                ..setEntry(3, 2, .001)
                                ..rotateY(-.80 * (1 - formT))
                                ..rotateX(.53 * (1 - formT))
                                ..rotateZ(.055)
                                ..scaleByDouble(
                                    .28 + .72 * formT, .20 + .80 * formT, 1, 1),
                              child: Opacity(opacity: formT, child: child),
                            ),
                          ),
                      ],
                    );
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        top: 4,
                        right: 0,
                        width: width * .19,
                        height: 104,
                        child: Tooltip(
                          message: widget.saveLabel,
                          child: Semantics(
                            button: true,
                            enabled: !_saving,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _saving ? null : _save,
                              child: const CustomPaint(
                                painter: LetterWritingModel(
                                    inkBottle: false, enabled: true),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        bottom: 0,
                        left: width * .06,
                        right: width * .14,
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            color: _paper,
                            image: DecorationImage(
                              image: AssetImage(
                                  'assets/window_home/parchment.webp'),
                              fit: BoxFit.cover,
                              opacity: .32,
                            ),
                            boxShadow: [
                              BoxShadow(
                                  color: Color(0x66402a17),
                                  blurRadius: 16,
                                  offset: Offset(1, 8)),
                            ],
                          ),
                          child: CharacterEditScreen.letter(
                            key: _form,
                            character: widget.character,
                          ),
                        ),
                      ),
                      if (_saving)
                        Positioned(
                          right: 6,
                          top: 50,
                          child: Semantics(
                            label: l10n.save,
                            child: const SizedBox.square(
                              dimension: 17,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

Future<bool> openFriendPaperCut(
  BuildContext context, {
  required String name,
  required Future<void> Function() onDelete,
}) async {
  return await _showPaperAction<bool>(
        context,
        shade: const Color(0x9920140b),
        child: (_) => _FriendPaperCutter(name: name, onDelete: onDelete),
      ) ??
      false;
}

double _cutHeight(int cut, double x) => .30 + .185 * cut + (x - .5) * .115;

class _FriendPaperCutter extends StatefulWidget {
  const _FriendPaperCutter({required this.name, required this.onDelete});

  final String name;
  final Future<void> Function() onDelete;

  @override
  State<_FriendPaperCutter> createState() => _FriendPaperCutterState();
}

class _FriendPaperCutterState extends State<_FriendPaperCutter> {
  int _cuts = 0;
  bool _deleting = false;
  String? _error;
  bool? _fromLeft;
  double? _tip;

  void _start(Offset p, Size size) {
    if (_deleting) return;
    final x = p.dx / size.width;
    final onLine = (p.dy - size.height * _cutHeight(_cuts, x)).abs() <= 22;
    _fromLeft = onLine && (x <= .15 || x >= .85) ? x < .5 : null;
    setState(() => _tip = _fromLeft == null ? null : x.clamp(0, 1).toDouble());
  }

  void _move(Offset p, Size size) {
    if (_fromLeft == null || _deleting) return;
    final x = (p.dx / size.width).clamp(0, 1).toDouble();
    if ((p.dy - size.height * _cutHeight(_cuts, x)).abs() > 27) {
      _resetGesture();
      return;
    }
    setState(() => _tip = x);
  }

  void _resetGesture() {
    _fromLeft = null;
    if (_tip != null) setState(() => _tip = null);
  }

  Future<void> _end() async {
    final x = _tip;
    final valid = x != null && (_fromLeft == true ? x >= .87 : x <= .13);
    _resetGesture();
    if (!valid || _deleting) return;
    setState(() {
      _cuts++;
      _error = null;
      _deleting = _cuts == 3;
    });
    if (!_deleting) return;
    try {
      final duration = _paperMotion(context);
      await Future.wait<void>(
          [widget.onDelete(), Future<void>.delayed(duration)]);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        final cause = error is DioException ? error.error : error;
        setState(() {
          _cuts = 2;
          _deleting = false;
          _error = cause is ApiException ? cause.message : l10n.deleteFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final duration = _paperMotion(context);
    return PopScope(
      canPop: !_deleting,
      child: Center(
        child: LayoutBuilder(builder: (context, limits) {
          final size = Size(math.min(330, limits.maxWidth * .75),
              math.min(330, limits.maxHeight * .55));
          return SizedBox(
            width: size.width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.deleteFriendConfirm(widget.name),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Color(0xffffefcd), fontSize: 14)),
                const SizedBox(height: 10),
                Semantics(
                  label: l10n.letterCutHint,
                  child: GestureDetector(
                    key: const ValueKey('friend-paper-cut'),
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (details) => _start(details.localPosition, size),
                    onPanUpdate: (details) =>
                        _move(details.localPosition, size),
                    onPanCancel: _resetGesture,
                    onPanEnd: (_) => _end(),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: _cuts.toDouble()),
                      duration: duration,
                      builder: (_, value, __) => CustomPaint(
                        size: size,
                        painter: _CutPaperPainter(
                          cuts: _cuts,
                          spread: value,
                          tip: _tip,
                          fromLeft: _fromLeft,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(l10n.letterCutHint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Color(0xffffefcd), fontSize: 13)),
                Semantics(
                  liveRegion: true,
                  child: Text(_error ?? l10n.letterCutProgress(_cuts),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Color(0xffffefcd), fontSize: 13)),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class _CutPaperPainter extends CustomPainter {
  const _CutPaperPainter({
    required this.cuts,
    required this.spread,
    required this.tip,
    required this.fromLeft,
  });

  final int cuts;
  final double spread;
  final double? tip;
  final bool? fromLeft;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    Offset point(int line, int index) {
      final x = index / 24;
      if (line == 0 || line == 4) return Offset(w * x, line == 0 ? 0 : h);
      final grain = cuts >= line && index != 0 && index != 24
          ? math.sin(index * 4.7) * 1.45
          : 0;
      return Offset(w * x, h * _cutHeight(line - 1, x) + grain);
    }

    final ink = Paint()
      ..color = const Color(0xff926747)
      ..strokeWidth = 1.5;
    for (var strip = 0; strip <= 3; strip++) {
      final path = Path()..moveTo(point(strip, 0).dx, point(strip, 0).dy);
      for (var i = 1; i <= 24; i++) {
        final p = point(strip, i);
        path.lineTo(p.dx, p.dy);
      }
      for (var i = 24; i >= 0; i--) {
        final p = point(strip + 1, i);
        path.lineTo(p.dx, p.dy);
      }
      path.close();
      final separation = math.min(spread, strip.toDouble());
      canvas.save();
      canvas.translate(
          (strip.isOdd ? -2.0 : 2.0) * separation, 7 * separation - 8 * spread);
      canvas.drawShadow(path, const Color(0xff503722), 2, false);
      canvas.drawPath(path, Paint()..color = _paper);
      if (strip == cuts && cuts < 3) {
        for (var i = 0; i < 24; i += 2) {
          canvas.drawLine(point(strip + 1, i), point(strip + 1, i + 1), ink);
        }
        if (tip case final x?) {
          final start = fromLeft == true ? 0.0 : 1.0;
          final stroke = Paint()
            ..color = _ink
            ..strokeWidth = 2.6;
          canvas.drawLine(Offset(w * start, h * _cutHeight(cuts, start)),
              Offset(w * x, h * _cutHeight(cuts, x)), stroke);
          canvas.save();
          canvas.translate(w * x - 20, h * _cutHeight(cuts, x) - 19);
          if (fromLeft == false) {
            canvas.translate(40, 0);
            canvas.scale(-1, 1);
          }
          const _ScissorsPainter().paint(canvas, const Size(40, 38));
          canvas.restore();
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_CutPaperPainter oldDelegate) =>
      cuts != oldDelegate.cuts ||
      spread != oldDelegate.spread ||
      tip != oldDelegate.tip ||
      fromLeft != oldDelegate.fromLeft;
}

class _CranePainter extends CustomPainter {
  const _CranePainter(this.open);
  final double open;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fold = math.sin(open * math.pi / 2);
    final center = Offset(w * .52, h * .59);
    final head = Offset(w * .10, h * (.26 - .11 * fold));
    final neck = Offset(w * .34, h * .49);
    final tail = Offset(w * .92, h * (.29 - .14 * fold));
    final tipA = Offset(w * (.31 - .18 * fold), h * (.10 + .09 * fold));
    final tipB = Offset(w * (.72 + .17 * fold), h * (.87 - .09 * fold));
    void face(List<Offset> points, Color color) {
      final path = Path()..addPolygon(points, true);
      canvas.drawShadow(path, const Color(0xff574127), 1.7, false);
      canvas.drawPath(path, Paint()..color = color);
      canvas.drawPath(
          path,
          Paint()
            ..color = const Color(0x55745030)
            ..strokeWidth = .65
            ..style = PaintingStyle.stroke);
    }

    face([center, tipA, Offset(w * .53, h * .40)], const Color(0xfff4dfaf));
    face([neck, Offset(w * .22, h * .36), head], const Color(0xffd0a572));
    face([center, neck, Offset(w * .22, h * .36), Offset(w * .46, h * .71)],
        const Color(0xfff6e7c3));
    face([center, tail, Offset(w * .64, h * .68)], const Color(0xffdfbb88));
    face([center, Offset(w * .46, h * .71), Offset(w * .64, h * .68)],
        const Color(0xffce9c56));
    face([center, tipB, Offset(w * .64, h * .68)], const Color(0xffefcf9a));
  }

  @override
  bool shouldRepaint(_CranePainter oldDelegate) => open != oldDelegate.open;
}

class _ScissorsPainter extends CustomPainter {
  const _ScissorsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width * .51, size.height * .50);
    canvas.rotate(-.58);
    final steel = Paint()
      ..shader = const LinearGradient(colors: [
        Color(0xff514943),
        Color(0xffe8e2d6),
        Color(0xff8c8379),
      ]).createShader(const Rect.fromLTWH(-4, -15, 32, 28));
    for (final sign in [-1, 1]) {
      final blade = Path()
        ..addPolygon([
          const Offset(-4, 1),
          Offset(25, sign * 12.0),
          Offset(19, sign * 6.0),
          Offset(-3, sign * 4.0),
        ], true);
      canvas.drawPath(blade, steel);
      canvas.drawLine(
          Offset(-4, sign * 2.0),
          Offset(-10, sign * 7.0),
          Paint()
            ..color = const Color(0xff7b4534)
            ..strokeWidth = 5);
      canvas.drawOval(
          Rect.fromCenter(
              center: Offset(-17, sign * 9.0), width: 16, height: 12),
          Paint()
            ..color = const Color(0xff974d3d)
            ..strokeWidth = 3.5
            ..style = PaintingStyle.stroke);
    }
    canvas.drawCircle(
        Offset.zero, 2.7, Paint()..color = const Color(0xff554b43));
    canvas.drawCircle(
        const Offset(-.5, -.5), 1, Paint()..color = const Color(0xffe7dace));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScissorsPainter oldDelegate) => false;
}
