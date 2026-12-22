import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/tokens.dart';
import 'chat_emoji_panel.dart';
import 'letter_writing_model.dart';
import '../../models/character.dart';
import '../../services/api_client.dart';
import 'package:ai_companion/widgets/display_size_image.dart';

const _ink = Color(0xff4b3122);

class LetterPhotoImage extends StatelessWidget {
  const LetterPhotoImage(
      {super.key, required this.character, required this.size});
  final AICharacter character;
  final double size;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final initials = ColoredBox(
      color: const Color(0xffdfbea0),
      child: Center(
          child: Text(
              character.name.characters.firstOrNull ?? l10n.selectFriend,
              maxLines: 1,
              style: TextStyle(color: _ink, fontSize: size * .5))),
    );
    final url = character.avatarUrl;
    return SizedBox.square(
        dimension: size,
        child: url == null || url.isEmpty
            ? initials
            : displayNetworkImage(
              ApiClient().resolveUrl(url),
              context: context, displaySize: size,
                fit: BoxFit.cover, errorBuilder: (_, __, ___) => initials));
  }
}

class LetterPortrait extends StatelessWidget {
  const LetterPortrait(
      {super.key,
      required this.photo,
      this.onTap,
      this.onLongPress,
      this.mood = '',
      this.idSticker});
  final String mood;
  final String? idSticker;
  final Widget photo;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Transform.rotate(
      angle: -.06,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: const Color(0xfffff4dc),
            elevation: 2,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Padding(padding: const EdgeInsets.all(2), child: photo),
            ),
          ),
          const Positioned(
            top: -16,
            left: 4,
            child: IgnorePointer(
                child: CustomPaint(size: Size(21, 38), painter: _MetalClip())),
          ),
          if (idSticker != null || mood.isNotEmpty)
            Positioned(
              right: -6,
              bottom: -4,
              child: IgnorePointer(
                  child: Transform.rotate(
                angle: .18,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: const Color(0xfffffdf5),
                      shape: idSticker == null ? BoxShape.circle : BoxShape.rectangle,
                      borderRadius: idSticker == null ? null : BorderRadius.circular(3),
                      boxShadow: const [
                        BoxShadow(
                            color: Color(0x55765330),
                            blurRadius: 2,
                            offset: Offset(0, 1))
                      ]),
                  child: Padding(
                      padding: EdgeInsets.symmetric(
                          horizontal: idSticker == null ? 2 : 4, vertical: 2),
                      child: Text(idSticker ?? mood,
                          style: TextStyle(
                            color: _ink,
                            fontSize: idSticker == null ? 14 : 11,
                            height: 1.1,
                          ))),
                ),
              )),
            ),
          if (onTap != null)
            Positioned.fill(
                child: IgnorePointer(
              child: Semantics(label: l10n.tapAvatarToChange),
            )),
        ],
      ),
    );
  }
}

class LetterCorner extends StatelessWidget {
  const LetterCorner({super.key, required this.label, this.onTap});
  static const double extent = 43;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ClipPath(
      clipper: const _CornerTriangle(),
      child: Semantics(
        button: true,
        label: label.isEmpty ? l10n.roomLetterTurn : label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: const CustomPaint(
              size: Size.square(extent), painter: _CornerStitch()),
        ),
      ),
    );
  }
}

class LetterDraft {
  final text = TextEditingController();
  final focus = FocusNode();
  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class LetterDraftBubble extends StatelessWidget {
  static const _textInset = 11.0;
  const LetterDraftBubble({
    super.key,
    required this.draft,
    this.paperRight = 0,
    required this.active,
    required this.onEdit,
    required this.onSend,
    required this.onChanged,
    required this.busy,
    required this.onRemove,
  });
  final LetterDraft draft;
  final double paperRight;
  final bool active, busy;
  final VoidCallback onEdit, onChanged, onRemove;
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final textStyle = Theme.of(context).textTheme.bodyLarge!.copyWith(
          color: _ink,
          letterSpacing: 0,
        );
    return Align(
      alignment: Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: .72,
        child: Padding(
          padding: EdgeInsets.only(top: 5, bottom: 5,
              right: (42 - paperRight).clamp(0.0, 42.0)),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!busy)
                        _LetterTool(
                          icon: Icons.close,
                          label: l10n.cancel,
                          action: onRemove,
                        )
                      else
                        const SizedBox(width: 44),
                      Flexible(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: draft.text,
                          builder: (context, value, child) {
                            final width = TextPainter(
                              textDirection: Directionality.of(context),
                              textScaler: MediaQuery.textScalerOf(context),
                            );
                            double measure(String text) {
                              width.text =
                                  TextSpan(text: text, style: textStyle);
                              width.layout();
                              return width.maxIntrinsicWidth;
                            }

                            final minimum = measure(l10n.inputHint);
                            final textWidth = measure(value.text);
                            width.dispose();
                            return SizedBox(
                              width: (textWidth > minimum ? textWidth : minimum)
                                      .ceilToDouble() +
                                  2 * _textInset +
                                  4,
                              child: child,
                            );
                          },
                          child: CustomPaint(
                            painter: _PencilOutline(active: active),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: _textInset),
                              child: TextField(
                                controller: draft.text,
                                focusNode: draft.focus,
                                readOnly: busy,
                                onTap: onEdit,
                                onChanged: (_) => onChanged(),
                                minLines: 1,
                                maxLines: 6,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                style: textStyle,
                                decoration: InputDecoration(
                                  hintText: l10n.inputHint,
                                  filled: false,
                                  isDense: true,
                                  border: InputBorder.none,
                                  contentPadding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (active)
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 0, // Track the visible portion of multiline drafts.
                  width: AppSpacing.sm + _textInset,
                  child: _WritingProp(
                    label: l10n.send,
                    action: onSend,
                    modelSize: 120,
                    sending: true,
                    modelRight: AppSpacing.sm - 79,
                    modelTop: -88,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class LetterDock extends StatefulWidget {
  const LetterDock({
    super.key,
    required this.characterId,
    required this.writing,
    required this.onDraft,
    required this.onImage,
    required this.onFile,
    required this.onPhone,
    required this.loadTimers,
    required this.deleteTimer,
    required this.still,
  });
  final int characterId;
  final bool writing, still;
  final VoidCallback? onDraft, onImage, onFile, onPhone;
  final Future<List<Map<String, dynamic>>> Function(int) loadTimers;
  final Future<void> Function(int, int) deleteTimer;

  @override
  State<LetterDock> createState() => _LetterDockState();
}

class _LetterDockState extends State<LetterDock> {
  bool _emoji = false;
  Future<List<Map<String, dynamic>>>? _timers;

  void _loadTimers() {
    final id = widget.characterId;
    final future = widget.loadTimers(id);
    setState(() {
      _timers = future;
    });
  }

  @override
  void didUpdateWidget(LetterDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.characterId != widget.characterId) {
      _timers = null;
      _emoji = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final timers = _timers;
    final duration =
        widget.still ? Duration.zero : const Duration(milliseconds: 280);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 5),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (timers != null)
          TweenAnimationBuilder<double>(
            duration: duration,
            tween: Tween(begin: 0, end: 1),
            curve: Curves.easeOutCubic,
            builder: (_, reveal, child) => ClipRect(
                child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: reveal,
              child: child,
            )),
            child: _PaperTimerSlip(
              timers: timers,
              onClose: () => setState(() => _timers = null),
              onRetry: _loadTimers,
              onDelete: (timerId) async {
                final id = widget.characterId;
                await widget.deleteTimer(id, timerId);
                if (mounted &&
                    widget.characterId == id &&
                    identical(_timers, timers)) {
                  _loadTimers();
                }
              },
            ),
          ),
        Stack(clipBehavior: Clip.none, children: [
          ClipPath(
            clipper: const _TornPaper(),
            child: ColoredBox(
              color: const Color(0xfff8e7c7),
              child: _emoji
                  ? TapRegion(
                      consumeOutsideTaps: true,
                      onTapOutside: (_) => setState(() => _emoji = false),
                      child: ChatEmojiPanelSheet(
                        onClose: () => setState(() => _emoji = false),
                        inlineHeight: 164,
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 3),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 10, right: 61),
                        child: Row(children: [
                          for (final (icon, label, action) in [
                            (Icons.image_outlined, l10n.image, widget.onImage),
                            (
                              Icons.description_outlined,
                              l10n.file,
                              widget.onFile
                            ),
                            (
                              Icons.emoji_emotions_outlined,
                              l10n.chatEmoji,
                              () {
                                FocusScope.of(context).unfocus();
                                setState(() {
                                  _emoji = true;
                                  _timers = null;
                                });
                              }
                            ),
                            (
                              Icons.timer_outlined,
                              l10n.letterTimer,
                              () {
                                FocusScope.of(context).unfocus();
                                if (timers == null) {
                                  _loadTimers();
                                } else {
                                  setState(() => _timers = null);
                                }
                              }
                            ),
                            (
                              Icons.phone_outlined,
                              l10n.letterPhone,
                              widget.onPhone
                            ),
                          ])
                            Expanded(
                                child: _LetterTool(
                                    icon: icon,
                                    label: label,
                                    action: action,
                                    caption: true)),
                        ]),
                      ),
                    ),
            ),
          ),
          if (!_emoji)
            Positioned(
              right: 3,
              bottom: 3,
              child: _WritingProp(
                label: widget.writing ? l10n.letterNewBubble : l10n.letterWrite,
                action: widget.onDraft,
                inkBottle: widget.writing,
                modelSize: widget.writing ? 78 : 100,
                modelRight: widget.writing ? -16 : -26,
                modelTop: widget.writing ? -17 : -43,
              ),
            ),
          Positioned(
            bottom: -13,
            left: 14,
            child: IgnorePointer(
              child: Transform.rotate(
                angle: 2.37,
                child: const CustomPaint(
                    size: Size(22, 42), painter: _MetalClip()),
              ),
            ),
          ),
        ]),
      ]),
    );
  }
}

class _WritingProp extends StatefulWidget {
  const _WritingProp({
    required this.label,
    required this.action,
    required this.modelSize,
    required this.modelRight,
    required this.modelTop,
    this.inkBottle = false,
    this.sending = false,
  });

  final String label;
  final VoidCallback? action;
  final double modelSize, modelRight, modelTop;
  final bool inkBottle, sending;

  @override
  State<_WritingProp> createState() => _WritingPropState();
}

class _WritingPropState extends State<_WritingProp> {
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final w = widget;
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) {
        var rect = MatrixUtils.transformRect(info.childPaintTransform,
          Rect.fromLTWH(info.childSize.width - w.modelRight - w.modelSize,
            w.modelTop, w.modelSize, w.modelSize));
        final scroll = Scrollable.maybeOf(this.context)?.context.findRenderObject();
        final overlay = Overlay.of(this.context).context.findRenderObject();
        final bounds = Offset.zero & info.overlaySize;
        final anchor = MatrixUtils.transformRect(info.childPaintTransform,
            Offset.zero & info.childSize);
        var allowed = bounds;
        if (scroll is RenderBox && overlay is RenderBox) {
          final viewport = MatrixUtils.transformRect(scroll.getTransformTo(overlay),
              Offset.zero & scroll.size);
          if (w.sending) {
            if (!anchor.overlaps(viewport)) return const SizedBox.shrink();
            // Keep the nib beside the first visible line of a tall draft.
            rect = rect.shift(Offset(0, (viewport.top - anchor.top).clamp(0.0, anchor.height)));
          } else if (!viewport.contains(anchor.center)) {
            return const SizedBox.shrink();
          }
          if (w.inkBottle) allowed = allowed.intersect(viewport);
        }
        if (w.sending) {
          // Neither the painted nib nor the touch tolerance may enter the bubble.
          allowed = allowed.intersect(Rect.fromLTRB(
              anchor.right - AppSpacing.sm + 1, 0, bounds.right, bounds.bottom));
        }
        final rim = rect.width * (w.sending ? .33 : .08);
        if (!w.inkBottle && bounds.width >= rect.width && bounds.height >= rect.height) {
          rect = rect.shift(Offset(
            rect.left.clamp(-rim, bounds.width - rect.width + rim) - rect.left,
            rect.top.clamp(0.0, bounds.height - rect.height) - rect.top,
          ));
        }
        final visible = rect.intersect(allowed);
        if (visible.isEmpty) return const SizedBox.shrink();
        return Stack(children: [Positioned.fromRect(rect: visible, child: Stack(children: [
          Positioned.fromRect(rect: rect.shift(-visible.topLeft), child: WritingToolTarget(
            inkBottle: w.inkBottle,
            child: Tooltip(message: w.label, child: Semantics(
              label: w.label.isEmpty ? l10n.send : w.label,
              button: true, enabled: w.action != null,
              child: Material(type: MaterialType.transparency, child: InkWell(onTap: w.action, child: CustomPaint(
                painter: LetterWritingModel(inkBottle: w.inkBottle, enabled: w.action != null),
              ))),
            )),
          )),
        ]))]);
      },
      child: const SizedBox(width: 46, height: 44),
    );
  }
}

class _LetterTool extends StatelessWidget {
  const _LetterTool(
      {required this.icon,
      required this.label,
      required this.action,
      this.caption = false});
  final IconData icon;
  final String label;
  final VoidCallback? action;
  final bool caption;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label.isEmpty ? l10n.send : label,
        child: InkWell(
          onTap: action,
          child: SizedBox(
              height: 44,
              width: 44,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon,
                      size: caption ? 16 : 22,
                      color: action == null ? const Color(0xff967d66) : _ink),
                  if (caption)
                    ExcludeSemantics(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _ink, fontSize: 10))),
                ],
              )),
        ),
      ),
    );
  }
}

class _PaperTimerSlip extends StatelessWidget {
  const _PaperTimerSlip(
      {required this.timers,
      required this.onClose,
      required this.onRetry,
      required this.onDelete});
  final Future<List<Map<String, dynamic>>> timers;
  final VoidCallback onClose, onRetry;
  final Future<void> Function(int) onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 9),
      padding: const EdgeInsets.symmetric(horizontal: 9),
      color: const Color(0xffebd3a8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(
              child: Text(l10n.eventClockTitle,
                  style: const TextStyle(
                      color: _ink, fontWeight: FontWeight.w600))),
          IconButton(
              onPressed: onClose,
              tooltip: l10n.close,
              icon: const Icon(Icons.expand_more)),
        ]),
        FutureBuilder<List<Map<String, dynamic>>>(
          future: timers,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                  padding: EdgeInsets.all(6), child: LinearProgressIndicator());
            }
            if (snapshot.hasError) {
              return TextButton(onPressed: onRetry, child: Text(l10n.retry));
            }
            final items = snapshot.data ?? [];
            if (items.isEmpty) {
              return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(l10n.eventClockEmpty));
            }
            return ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 140),
              child: ListView.builder(
                shrinkWrap: true,
                primary: false,
                padding: EdgeInsets.zero,
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final item = items[i];
                  final id = item['id'] as int?;
                  final owner = item['owner'] == 'user'
                      ? l10n.userPromised
                      : l10n.aiPromised;
                  final subject =
                      item['content_hint'] as String? ?? l10n.doSomething;
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('$owner${l10n.wrapTitleBracket(subject)}'),
                    subtitle: Text(
                        '${item['left_minutes']}${l10n.minutesLater} ${item['due_at'] ?? ''}'),
                    trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: l10n.deleteTimerTooltip,
                        onPressed: id == null
                            ? null
                            : () async {
                                try {
                                  await onDelete(id);
                                } catch (_) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                            content: Text(l10n.deleteFailed)));
                                  }
                                }
                              }),
                  );
                },
              ),
            );
          },
        ),
      ]),
    );
  }
}

class _CornerTriangle extends CustomClipper<Path> {
  const _CornerTriangle();
  @override
  Path getClip(Size s) => Path()
    ..moveTo(0, 0)
    ..lineTo(s.width, 0)
    ..lineTo(s.width, s.height)
    ..close();
  @override
  bool shouldReclip(_CornerTriangle oldClipper) => false;
}

class _CornerStitch extends CustomPainter {
  const _CornerStitch();
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = const Color(0xb0876443)
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    for (var t = 3.0; t < size.width - 2; t += 6) {
      canvas.drawLine(Offset(t, t - 1), Offset(t + 2.6, t + 1.6), ink);
    }
  }

  @override
  bool shouldRepaint(_CornerStitch oldDelegate) => false;
}

class _PencilOutline extends CustomPainter {
  const _PencilOutline({required this.active});
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(13, 2)
      ..cubicTo(w * .44, .7, w * .82, 2.7, w - 12, 2)
      ..quadraticBezierTo(w - 2, 1, w - 3, 12)
      ..lineTo(w - 3, h - 11)
      ..lineTo(w - 2, h - 2)
      ..lineTo(w - 13, h - 6)
      ..cubicTo(w * .66, h - 3, w * .29, h - 7, 12, h - 5)
      ..quadraticBezierTo(2, h - 5, 3, h - 17)
      ..lineTo(2, 13)
      ..quadraticBezierTo(1.5, 2, 13, 2);
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = active ? const Color(0xff8e623f) : const Color(0x9b8b6e50);
    canvas.drawPath(path, ink);
    canvas.save();
    canvas.translate(.7, -.8);
    ink.color = const Color(0x407b5539);
    ink.strokeWidth = .55;
    canvas.drawPath(path, ink);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PencilOutline oldDelegate) =>
      oldDelegate.active != active;
}

class _MetalClip extends CustomPainter {
  const _MetalClip();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final wire = Path()
      ..moveTo(w * .27, h * .67)
      ..lineTo(w * .27, h * .22)
      ..cubicTo(w * .27, h * .02, w * .81, h * .02, w * .81, h * .22)
      ..lineTo(w * .81, h * .77)
      ..cubicTo(w * .81, h * .99, w * .08, h * .99, w * .08, h * .77)
      ..lineTo(w * .08, h * .29)
      ..cubicTo(w * .08, h * .20, w * .59, h * .18, w * .59, h * .31)
      ..lineTo(w * .59, h * .71);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.save();
    canvas.translate(1.1, 1.4);
    canvas.drawPath(
        wire,
        brush
          ..strokeWidth = 3.5
          ..color = const Color(0x7a463b32));
    canvas.restore();
    canvas.drawPath(
        wire,
        brush
          ..strokeWidth = 2.9
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xfffdf6de),
              Color(0xff656768),
              Color(0xffe2e0d4),
              Color(0xff5d5f60)
            ],
            stops: [0, .35, .63, 1],
          ).createShader(Offset.zero & size));
    canvas.save();
    canvas.translate(-.47, -.40);
    canvas.drawPath(
        wire,
        brush
          ..shader = null
          ..strokeWidth = .7
          ..color = const Color(0xe4fff9e6));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MetalClip oldDelegate) => false;
}

class _TornPaper extends CustomClipper<Path> {
  const _TornPaper();
  @override
  Path getClip(Size size) {
    final path = Path()
      ..moveTo(0, 1)
      ..lineTo(size.width, 1)
      ..lineTo(size.width, size.height - 1);
    for (double x = size.width - 5; x > 0; x -= 7) {
      path.lineTo(x, size.height - 1 - (x.round().isOdd ? 3 : 0));
    }
    return path
      ..lineTo(0, size.height - 2)
      ..close();
  }

  @override
  bool shouldReclip(_TornPaper oldClipper) => false;
}
