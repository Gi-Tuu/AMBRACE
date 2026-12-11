import 'dart:async';
import 'dart:math' as math;

import 'letter_cassette_controls.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

import '../character/character_edit_screen.dart';
import 'room_object_route.dart';

enum _Step {
  writing,
  packing,
  review,
  extracting,
  stamping,
  submitting,
  reopening
}

class LetterDraftLayout {
  const LetterDraftLayout({
    required this.phase,
    required this.sheet,
    required this.envelope,
    required this.extract,
    required this.seal,
    required this.angle,
    required this.envelopeAngle,
    this.turning = false,
    this.back = false,
    this.faceWidth = 1,
    this.tape,
    this.tapePanel,
    this.tapeAngle = 0,
    this.tapeMoving = false,
  });

  factory LetterDraftLayout.fromJson(Map<String, dynamic> data) {
    Rect rect(String key) {
      final [left, top, width, height] = (data[key] as List).cast<num>();
      return Rect.fromLTWH(
          left.toDouble(), top.toDouble(), width.toDouble(), height.toDouble());
    }

    return LetterDraftLayout(
      phase: data['phase'] as String,
      sheet: rect('sheet'),
      envelope: rect('envelope'),
      extract: rect('extract'),
      seal: rect('seal'),
      angle: (data['angle'] as num).toDouble(),
      envelopeAngle: (data['envelopeAngle'] as num).toDouble(),
      turning: data['turning'] == true,
      back: data['back'] == true,
      faceWidth: (data['faceWidth'] as num?)?.toDouble() ?? 1,
      tape: data['tape'] == null ? null : rect('tape'),
      tapePanel: data['tapePanel'] == null ? null : rect('tapePanel'),
      tapeAngle: (data['tapeAngle'] as num?)?.toDouble() ?? 0,
      tapeMoving: data['tapeMoving'] == true,
    );
  }

  final String phase;
  final Rect sheet, envelope, extract, seal;
  final double angle, envelopeAngle, faceWidth;
  final bool turning, back, tapeMoving;
  final Rect? tape, tapePanel;
  final double tapeAngle;
}

/// Reuses the room's writing, packing and stamping flow on devices without
/// the room scene.
Future<bool> showLetterDraft(BuildContext context) async {
  final created = await showRoomObject(
    context,
    paper: true,
    fullscreen: true,
    builder: (_) => const _StandaloneLetterDraft(),
  );
  return created == true;
}

class _StandaloneLetterDraft extends StatefulWidget {
  const _StandaloneLetterDraft();

  @override
  State<_StandaloneLetterDraft> createState() => _StandaloneLetterDraftState();
}

class _StandaloneLetterDraftState extends State<_StandaloneLetterDraft>
    with SingleTickerProviderStateMixin {
  final _draft = GlobalKey<LetterDraftOverlayState>();
  late final _flip = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  String _phase = 'writing';
  bool _flipped = false;
  bool _cassette = false;

  @override
  void dispose() {
    _flip.dispose();
    super.dispose();
  }

  Future<void> _turn() async {
    if (!MediaQuery.disableAnimationsOf(context)) {
      try {
        await _flip.forward(from: 0).orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (mounted) setState(() => _flipped = !_flipped);
  }

  void _act(String action) {
    if (action == 'flip') {
      unawaited(_turn());
      return;
    }
    setState(() {
      switch (action) {
        case 'pack':
        case 'reopen':
          _phase = 'review';
        case 'extract':
          _phase = 'writing';
        case 'stamp':
          _phase = 'sealed';
        case 'tape-open':
          _cassette = true;
        case 'tape-close':
          _cassette = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final writing = _phase == 'writing';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _draft.currentState?.back();
      },
      child: SafeArea(
        child: Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 490, maxHeight: 780),
              child: Semantics(
                label: l10n.createFriend,
                child: AnimatedBuilder(
                  animation: _flip,
                  builder: (context, child) {
                    final moving = _flip.isAnimating;
                    final progress = _flip.value;
                    return LetterDraftOverlay(
                      key: _draft,
                      drawFallback: true,
                      layout: LetterDraftLayout(
                        phase: _phase,
                        sheet: const Rect.fromLTWH(.08, .07, .73, .84),
                        envelope: writing
                            ? const Rect.fromLTWH(.37, .52, .59, .30)
                            : const Rect.fromLTWH(.11, .35, .78, .35),
                        extract: const Rect.fromLTWH(.17, .36, .66, .12),
                        seal: const Rect.fromLTWH(.25, .51, .50, .15),
                        angle: .045,
                        envelopeAngle: writing ? -.10 : 0,
                        turning: moving,
                        back: moving && progress >= .5 ? !_flipped : _flipped,
                        faceWidth: moving
                            ? math.cos(math.pi * progress).abs().clamp(.02, 1.0)
                            : 1,
                        tape: const Rect.fromLTWH(.80, .83, .18, .08),
                        tapePanel: _cassette
                            ? const Rect.fromLTWH(.11, .30, .78, .40)
                            : null,
                      ),
                      onSceneAction: _act,
                      onClose: (created) => Navigator.of(context).pop(created),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LetterDraftOverlay extends StatefulWidget {
  const LetterDraftOverlay({
    super.key,
    required this.layout,
    required this.onSceneAction,
    this.onModelTap,
    required this.onClose,
    this.drawFallback = false,
  });

  final LetterDraftLayout layout;
  final ValueChanged<String> onSceneAction;
  final ValueChanged<Offset>? onModelTap;
  final ValueChanged<bool> onClose;
  final bool drawFallback;

  @override
  LetterDraftOverlayState createState() => LetterDraftOverlayState();
}

class LetterDraftOverlayState extends State<LetterDraftOverlay> {
  final _form = GlobalKey<CharacterEditScreenState>();
  _Step _step = _Step.writing;
  bool _canExtract = true;
  bool? _turnTarget;
  bool _tapeOpen = false;

  bool get _tapeBusy =>
      _tapeOpen || widget.layout.tapeMoving || widget.layout.tapePanel != null;

  void _setTape(bool open) {
    if (_step != _Step.writing ||
        _turning ||
        widget.layout.tapeMoving ||
        open == _tapeOpen ||
        (!open && widget.layout.tapePanel == null)) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _tapeOpen = open);
    widget.onSceneAction(open ? 'tape-open' : 'tape-close');
  }

  bool get _turning => widget.layout.turning || _turnTarget != null;

  @override
  void didUpdateWidget(LetterDraftOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final phase = widget.layout.phase;
    if (!widget.layout.turning && widget.layout.back == _turnTarget) {
      _turnTarget = null;
    }
    if (phase == 'review' &&
        (_step == _Step.packing || _step == _Step.reopening)) {
      _step = _Step.review;
    } else if (phase == 'writing' && _step == _Step.extracting) {
      _form.currentState?.extractLetter();
      _step = _Step.writing;
    } else if (phase == 'sealed' && _step == _Step.stamping) {
      _step = _Step.submitting;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_submit());
      });
    }
  }

  void handleModelTap(String target) {
    switch (target) {
      case 'pack': _pack(); break;
      case 'stamp': _stamp(); break;
      case 'extract': _extract(); break;
      case 'tape': _setTape(true); break;
      case 'close-tape': _setTape(false); break;
      case 'blank': if (_step == _Step.writing && !_tapeBusy) back(); break;
    }
  }

  void _pack() {
    if (_step != _Step.writing ||
        _turning ||
        _tapeBusy ||
        _form.currentState?.packLetter() != true) {
      return;
    }
    setState(() => _step = _Step.packing);
    widget.onSceneAction('pack');
  }

  void _turnLetter() {
    if (_step != _Step.writing || _turning || _tapeBusy) return;
    FocusScope.of(context).unfocus();
    setState(() => _turnTarget = !widget.layout.back);
    widget.onSceneAction('flip');
  }

  void _extract() {
    if (_step != _Step.review || !_canExtract) return;
    setState(() => _step = _Step.extracting);
    widget.onSceneAction('extract');
  }

  void _stamp() {
    if (_step != _Step.review) return;
    setState(() => _step = _Step.stamping);
    widget.onSceneAction('stamp');
  }

  Future<void> _submit() async {
    final result = await _form.currentState!.stampLetter();
    if (!mounted) return;
    if (result == LetterSubmission.created) {
      widget.onClose(true);
      return;
    }
    setState(() {
      _canExtract = result == LetterSubmission.rejected;
      _step = _Step.reopening;
    });
    widget.onSceneAction('reopen');
  }

  void back() {
    if (_turning) return;
    if (_tapeBusy) {
      _setTape(false);
      return;
    }
    if (_step == _Step.writing || (_step == _Step.review && !_canExtract)) {
      FocusScope.of(context).unfocus();
      widget.onClose(false);
    } else {
      _extract();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final layout = widget.layout;
    final writing = _step == _Step.writing;
    final review = _step == _Step.review;
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth, height = constraints.maxHeight;
      Rect place(Rect r) => Rect.fromLTWH(
          r.left * width, r.top * height, r.width * width, r.height * height);
      const ink = Color(0xff4a2c1e);
      final envelope = layout.envelope;
      final sheetRect = place(layout.sheet);
      // The raised cassette sits in front of the sheet, so punch its outline out
      // of the Flutter paper layer instead of hiding the whole sheet.
      Rect? tapeHole;
      if (!widget.drawFallback && _tapeOpen && layout.tapePanel != null) {
        final panel = place(layout.tapePanel!);
        tapeHole = Rect.fromCenter(
          center:
              Offset(panel.center.dx, panel.center.dy + panel.height * 0.134),
          width: panel.width * 1.10,
          height: panel.height * 1.48,
        ).shift(-sheetRect.topLeft);
      }
      final exposedEnvelope = Rect.fromLTWH(
        envelope.right - envelope.width * .24,
        envelope.top + envelope.height * .13,
        envelope.width * .22,
        envelope.height * .70,
      );

      void pickModel(TapUpDetails event) {
        final box = context.findRenderObject() as RenderBox;
        final local = box.globalToLocal(event.globalPosition);
        widget.onModelTap?.call(Offset(local.dx / width, local.dy / height));
      }

      Widget hotspot(
        Rect bounds,
        String label,
        VoidCallback action, {
        double angle = 0,
        Alignment alignment = Alignment.center,
        Color color = ink,
      }) {
        return Positioned.fromRect(
          key: ValueKey(label),
          rect: place(bounds),
          child: Transform.rotate(
            angle: angle,
            child: Semantics(
              container: true,
              button: true,
              label: label,
              onTap: action,
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onModelTap == null ? action : null,
                onTapUp: widget.onModelTap != null ? pickModel : null,
                child: Align(
                  alignment: alignment,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Georgia',
                        color: color,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        shadows: const [
                          Shadow(color: Color(0xffffe5b2), blurRadius: 3)
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      return Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: widget.onModelTap == null && writing && !_turning ? back : null,
            onTapUp: widget.onModelTap != null ? pickModel : null,
          ),
        ),
        if (widget.drawFallback)
          AnimatedPositioned.fromRect(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 240),
            rect: place(envelope),
            child: IgnorePointer(
              child: Transform.rotate(
                angle: layout.envelopeAngle,
                child: CustomPaint(
                  painter: _EnvelopePainter(
                      writing: writing, sealed: layout.phase == 'sealed'),
                ),
              ),
            ),
          ),
        if (writing && !_turning && !_tapeBusy)
          hotspot(exposedEnvelope, l10n.letterDraftPack, _pack,
              angle: layout.envelopeAngle),
        if (review && _canExtract)
          hotspot(layout.extract, l10n.letterDraftExtract, _extract),
        if (review)
          hotspot(layout.seal, _canExtract ? l10n.letterDraftStamp : l10n.retry,
              _stamp,
              alignment: Alignment.bottomCenter,
              color: const Color(0xffffefd1)),
        if (_step == _Step.submitting)
          Positioned(
            key: const ValueKey('submission-status'),
            left: 16,
            right: 16,
            top: place(layout.seal).top,
            child: Center(
              child: Semantics(
                liveRegion: true,
                child: Text(l10n.letterDraftSubmitting,
                    style: const TextStyle(
                        color: Color(0xffffefd1),
                        shadows: [Shadow(blurRadius: 4, color: Colors.black)])),
              ),
            ),
          ),
        Positioned.fill(
          child: CharacterEditScreen.letter(
            key: _form,
            letterBack: layout.back,
            onTurnLetter: _turnLetter,
            layoutWithTape: (paper, voiceControls) => Stack(children: [
              Positioned.fromRect(
                key: const ValueKey('letter-sheet'),
                rect: sheetRect,
                child: ClipPath(
                  clipper: _TapeHoleClipper(tapeHole),
                  child: Offstage(
                    offstage: !writing,
                    child: ExcludeFocus(
                      excluding: !writing || _tapeBusy,
                      child: Transform.rotate(
                        angle: layout.angle,
                        child: Transform.scale(
                          scaleX: layout.faceWidth,
                          scaleY: 1,
                          child: AbsorbPointer(
                            absorbing: _turning || _tapeBusy,
                            child: Listener(
                              behavior: HitTestBehavior.opaque,
                              child: DecoratedBox(
                                decoration: widget.drawFallback
                                    ? const BoxDecoration(
                                        color: Color(0xffeedfc1),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Color(0x66402a17),
                                            blurRadius: 12,
                                            offset: Offset(2, 5),
                                          )
                                        ],
                                      )
                                    : const BoxDecoration(),
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: paper,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (writing && !_turning && !_tapeBusy && layout.tape != null)
                hotspot(layout.tape!, l10n.voiceGroup, () => _setTape(true),
                    angle: layout.tapeAngle),
              if (writing && _tapeOpen && layout.tapePanel != null)
                Positioned.fromRect(
                  rect: place(layout.tapePanel!),
                  child: ColoredBox(
                    color: widget.drawFallback
                        ? const Color(0xffeedfc1)
                        : Colors.transparent,
                    child: LetterCassetteControls(
                      onClose: () => _setTape(false),
                      storageKey: 'draft-voice-controls',
                      controls: voiceControls,
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ]);
    });
  }
}

class _EnvelopePainter extends CustomPainter {
  const _EnvelopePainter({required this.writing, required this.sealed});

  final bool writing;
  final bool sealed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final w = size.width, h = size.height;
    canvas.drawShadow(Path()..addRect(rect), const Color(0xff302014), 8, true);
    canvas.drawRect(rect, Paint()..color = const Color(0xffc8a577));
    final flap = Path()
      ..moveTo(0, 0)
      ..lineTo(w / 2, h * .58)
      ..lineTo(w, 0)
      ..close();
    canvas.drawPath(flap, Paint()..color = const Color(0xffead0a5));
    final seam = Paint()
      ..color = const Color(0xff9b744d)
      ..strokeWidth = 1.1;
    canvas.drawLine(Offset.zero, Offset(w / 2, h * .58), seam);
    canvas.drawLine(Offset(w, 0), Offset(w / 2, h * .58), seam);
    canvas.drawLine(Offset(0, h), Offset(w * .38, h * .47), seam);
    canvas.drawLine(Offset(w, h), Offset(w * .62, h * .47), seam);
    if (!writing) {
      final center = Offset(w / 2, h * .60);
      final radius = (w * .11).clamp(17.0, 32.0).toDouble();
      canvas.drawCircle(center.translate(0, 2), radius,
          Paint()..color = const Color(0xff553124));
      canvas.drawCircle(
          center,
          radius,
          Paint()
            ..color =
                sealed ? const Color(0xff9d3d2f) : const Color(0xff793b2d));
      canvas.drawCircle(
          center,
          radius * .72,
          Paint()
            ..color = const Color(0x66e5a07c)
            ..strokeWidth = 1.4
            ..style = PaintingStyle.stroke);
    }
  }

  @override
  bool shouldRepaint(_EnvelopePainter old) =>
      old.writing != writing || old.sealed != sealed;
}

/// 把抬起的磁带轮廓从信纸层里挖空，让 3D 磁带自然露出来。
class _TapeHoleClipper extends CustomClipper<Path> {
  const _TapeHoleClipper(this.hole);

  final Rect? hole;

  @override
  Path getClip(Size size) {
    final outer = Path()..addRect(Offset.zero & size);
    final cut = hole;
    if (cut == null || cut.isEmpty) return outer;
    return Path.combine(
      PathOperation.difference,
      outer,
      Path()..addRRect(RRect.fromRectAndRadius(cut, const Radius.circular(10))),
    );
  }

  @override
  bool shouldReclip(_TapeHoleClipper oldClipper) => oldClipper.hole != hole;
}
