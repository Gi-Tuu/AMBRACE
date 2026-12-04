import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Decorative facade that repaints independently of the sign-in form.
///
/// `onMailbox`＝门外信箱热区（找回密码入口，2026-11-29）：与 painter 共用同一套
/// 缩放数学（350×269 坐标系等比缩放居中）；closeUp（进门特写）不显示信箱。
class EntranceDoor extends StatelessWidget {
  const EntranceDoor({
    super.key,
    required this.opening,
    this.closeUp = false,
    this.onMailbox,
    this.mailboxLabel,
  });

  final Animation<double> opening;
  final bool closeUp;
  final VoidCallback? onMailbox;
  final String? mailboxLabel;

  @override
  Widget build(BuildContext context) {
    final paint = ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _EntrancePainter(
            opening,
            closeUp: closeUp,
            dark: Theme.of(context).brightness == Brightness.dark,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
    final handler = onMailbox;
    if (handler == null || closeUp || mailboxLabel == null) return paint;
    return LayoutBuilder(builder: (context, bounds) {
      final scale = math.min(bounds.maxWidth / 350, bounds.maxHeight / 269);
      final dx = (bounds.maxWidth - 350 * scale) / 2;
      final dy = (bounds.maxHeight - 269 * scale) / 2;
      // 与 painter 里信箱绘制区域一致的命中区（略放宽留触控余量）
      const zone = Rect.fromLTRB(22, 140, 96, 240);
      final rect = Rect.fromLTWH(dx + zone.left * scale, dy + zone.top * scale,
          zone.width * scale, zone.height * scale);
      return Stack(children: [
        Positioned.fill(child: paint),
        Positioned.fromRect(
          rect: rect,
          child: Semantics(
            button: true,
            label: mailboxLabel,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: handler,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ]);
    });
  }
}

class _EntrancePainter extends CustomPainter {
  _EntrancePainter(this.opening, {required this.dark, required this.closeUp})
      : super(repaint: opening);

  final Animation<double> opening;
  final bool dark;
  final bool closeUp;

  static Path _arch(Rect rect) {
    final crown = Rect.fromLTWH(rect.left, rect.top, rect.width, rect.width);
    return Path()
      ..moveTo(rect.left, rect.bottom)
      ..lineTo(rect.left, crown.center.dy)
      ..arcTo(crown, math.pi, math.pi, false)
      ..lineTo(rect.right, rect.bottom)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final progress = Curves.easeInOutCubic.transform(opening.value);
    final wall = dark ? const Color(0xff303a34) : const Color(0xffae9d80);
    final litWall = dark ? const Color(0xff525044) : const Color(0xffe4d5b4);
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [wall, litWall, wall],
        ).createShader(bounds),
    );

    // Scale the doorway as a whole so the lintel and sill stay visible.
    final scale =
        math.min(size.width / (closeUp ? 248 : 350), size.height / 269);
    canvas.save();
    canvas.translate(
        (size.width - 350 * scale) / 2, (size.height - 269 * scale) / 2);
    canvas.scale(scale);

    final masonry = Paint()
      ..color = wall.withValues(alpha: .54)
      ..strokeWidth = 1;
    for (var course = 0; course < 7; course++) {
      final y = 19.0 + course * 32;
      canvas.drawLine(Offset(-400, y), Offset(750, y), masonry);
      for (var x = -400.0 + (course.isEven ? 0 : 39); x < 750; x += 78) {
        canvas.drawLine(Offset(x, y), Offset(x, y + 32), masonry);
      }
    }

    const surround = Rect.fromLTRB(101, 22, 249, 235);
    const openingRect = Rect.fromLTRB(115, 36, 235, 232);
    final aperture = _arch(openingRect);
    canvas.drawShadow(_arch(surround), const Color(0xff241f16), 7, false);
    canvas.drawPath(_arch(surround), Paint()..color = litWall);
    canvas.drawPath(
      _arch(const Rect.fromLTRB(107, 28, 243, 235)),
      Paint()..color = dark ? const Color(0xff76664b) : const Color(0xff8c7656),
    );

    canvas.save();
    canvas.clipPath(aperture);
    canvas.drawRect(
      openingRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff8e5536), Color(0xffffd49d), Color(0xffa8653e)],
        ).createShader(openingRect),
    );
    final mullion = Paint()..color = const Color(0xff925c3d);
    for (final x in [170.0, 192.0, 214.0]) {
      canvas.drawRect(Rect.fromLTWH(x, 90, 2, 85), mullion);
    }
    canvas.drawRect(const Rect.fromLTWH(167, 121, 53, 3), mullion);

    canvas.save();
    canvas.translate(openingRect.left, 0);
    canvas.scale(math.cos(progress * 1.43), 1);
    canvas.translate(-openingRect.left, 0);
    canvas.drawPath(
      aperture,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xff243b34), Color(0xff496354), Color(0xff283e35)],
        ).createShader(openingRect),
    );
    final groove = Paint()..color = const Color(0xff253b32);
    for (var x = 126.0; x < 235; x += 15) {
      canvas.drawRect(Rect.fromLTWH(x, 39, 1, 194), groove);
    }
    final trim = Paint()
      ..color = const Color(0xff78907a)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawPath(_arch(const Rect.fromLTRB(125, 48, 225, 223)), trim);
    canvas.drawRect(const Rect.fromLTRB(132, 150, 219, 210), trim);
    final brass = Paint()..color = const Color(0xffd6ad68);
    canvas.drawCircle(const Offset(214, 138), 4, brass);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(201, 137, 216, 140.5),
        const Radius.circular(2),
      ),
      brass,
    );
    canvas.restore();
    canvas.restore();

    final sill = Paint()
      ..color = dark ? const Color(0xff6e5b45) : const Color(0xff917552);
    canvas.drawRect(const Rect.fromLTRB(96, 231, 254, 237), sill);
    canvas.drawRect(
        const Rect.fromLTRB(85, 237, 265, 243), Paint()..color = litWall);
    canvas.drawRect(const Rect.fromLTRB(79, 243, 271, 249), sill);

    // 门外信箱（2026-11-29）：找回密码的信件入口，纯几何（无贴图）。
    final boxWood = Paint()
      ..color = dark ? const Color(0xff5d4a38) : const Color(0xff7d664e);
    final boxFace = Paint()
      ..color = dark ? const Color(0xff74604a) : const Color(0xffa58a6a);
    canvas.drawRect(const Rect.fromLTRB(51, 196, 59, 236), boxWood);
    final mailboxBox = RRect.fromRectAndRadius(
      const Rect.fromLTRB(30, 158, 80, 198),
      const Radius.circular(10),
    );
    canvas.drawShadow(Path()..addRRect(mailboxBox), const Color(0xff241f16), 3,
        false);
    canvas.drawRRect(mailboxBox, boxWood);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(36, 166, 74, 192),
        const Radius.circular(6),
      ),
      boxFace,
    );
    canvas.drawRect(
      const Rect.fromLTRB(42, 172, 68, 177),
      Paint()..color = const Color(0xff3a2e20),
    );
    final flag = Paint()..color = const Color(0xffb8443a);
    canvas.drawRect(const Rect.fromLTRB(78, 146, 81, 168), flag);
    canvas.drawRect(const Rect.fromLTRB(78, 146, 90, 152), flag);

    const lantern = Offset(278, 103);
    final halo = Rect.fromCircle(center: lantern, radius: 40);
    canvas.drawCircle(
      lantern,
      40,
      Paint()
        ..shader = RadialGradient(colors: [
          const Color(0xffffcb79).withValues(alpha: dark ? .67 : .45),
          const Color(0x00ffcb79),
        ]).createShader(halo),
    );
    final iron = Paint()..color = const Color(0xff33332a);
    canvas.drawRect(const Rect.fromLTRB(271, 90, 285, 117), iron);
    canvas.drawRect(
      const Rect.fromLTRB(274, 94, 282, 113),
      Paint()..color = const Color(0xffffd28c),
    );
    canvas.drawRect(const Rect.fromLTRB(268, 89, 288, 93), iron);
    canvas.drawRect(const Rect.fromLTRB(268, 114, 288, 118), iron);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EntrancePainter oldDelegate) =>
      dark != oldDelegate.dark ||
      closeUp != oldDelegate.closeUp ||
      opening != oldDelegate.opening;
}
