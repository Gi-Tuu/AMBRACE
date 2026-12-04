import 'dart:async';

import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

import '../character/character_edit_screen.dart';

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
    );
  }

  final String phase;
  final Rect sheet, envelope, extract, seal;
  final double angle, envelopeAngle, faceWidth;
  final bool turning, back;
}

class LetterDraftOverlay extends StatefulWidget {
  const LetterDraftOverlay({
    super.key,
    required this.layout,
    required this.onSceneAction,
    required this.onClose,
  });

  final LetterDraftLayout layout;
  final ValueChanged<String> onSceneAction;
  final ValueChanged<bool> onClose;

  @override
  LetterDraftOverlayState createState() => LetterDraftOverlayState();
}

class LetterDraftOverlayState extends State<LetterDraftOverlay> {
  final _form = GlobalKey<CharacterEditScreenState>();
  _Step _step = _Step.writing;
  bool _canExtract = true;
  bool? _turnTarget;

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

  void _pack() {
    if (_step != _Step.writing || _turning || _form.currentState?.packLetter() != true) {
      return;
    }
    setState(() => _step = _Step.packing);
    widget.onSceneAction('pack');
  }

  void _turnLetter() {
    if (_step != _Step.writing || _turning) return;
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
      final exposedEnvelope = Rect.fromLTWH(
        envelope.right - envelope.width * .24,
        envelope.top + envelope.height * .13,
        envelope.width * .22,
        envelope.height * .70,
      );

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
                onTap: action,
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
            onTap: writing && !_turning ? back : () {},
          ),
        ),
        if (writing && !_turning)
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
        Positioned.fromRect(
          key: const ValueKey('letter-sheet'),
          rect: place(layout.sheet),
          child: Offstage(
            offstage: !writing,
            child: ExcludeFocus(
              excluding: !writing,
              child: Transform.rotate(
                angle: layout.angle,
                child: Transform.scale(
                  scaleX: layout.faceWidth,
                  scaleY: 1,
                  child: AbsorbPointer(
                    absorbing: _turning,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: CharacterEditScreen.letter(
                          key: _form,
                          letterBack: layout.back,
                          onTurnLetter: _turnLetter,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}
