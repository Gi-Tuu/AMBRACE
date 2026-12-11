import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 纸面贴纸（2026-12-08 用户改口：标签不要文字，只要"图片的贴纸"）。
///
/// 手账式的剪贴图案：一笔剪影 + 白边 + 一层淡投影 + 轻微旋，画的是实物
/// （铅笔 / 书本 / 齿轮），不带说明文字；需要说明时挂 Semantics 与长按提示。
enum PaperStickerShape { pencil, book, gear }

class PaperSticker extends StatelessWidget {
  final PaperStickerShape shape;

  /// 长边像素（铅笔按这个宽度算高，其余按正方形算）。
  final double size;
  final double angle;
  final Color tint;
  final VoidCallback? onTap;

  /// 无障碍/长按提示用，不画出来。
  final String? semanticLabel;

  const PaperSticker({
    super.key,
    required this.shape,
    this.size = 44,
    this.angle = 0,
    this.tint = const Color(0xffe8dcc3),
    this.onTap,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final w = size;
    final h = shape == PaperStickerShape.pencil ? size * 0.36 : size;
    final sticker = Transform.rotate(
      angle: angle,
      child: CustomPaint(
        size: Size(w, h),
        painter: _StickerPainter(shape: shape, tint: tint, extent: Size(w, h)),
      ),
    );
    final body = Padding(padding: const EdgeInsets.all(5), child: sticker);
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: onTap == null
          ? body
          : GestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.deferToChild,
              child: body,
            ),
    );
  }
}

class _StickerPainter extends CustomPainter {
  final PaperStickerShape shape;
  final Color tint;

  final Size extent;

  const _StickerPainter({required this.shape, required this.tint, required this.extent});

  static const _ink = Color(0xff4a3a2a);

  Path _outline(Size size) => switch (shape) {
      PaperStickerShape.pencil => _pencil(size),
      PaperStickerShape.book => _book(size),
      PaperStickerShape.gear => _gear(size),
    };

  @override
  bool hitTest(Offset position) {
    final outline = _outline(extent);
    if (outline.contains(position)) return true;
    // The white trim extends 1.7 logical pixels outside the printed shape.
    for (var i = 0; i < 8; i++) {
      if (outline.contains(position + Offset.fromDirection(i * math.pi / 4, 1.7))) {
        return true;
      }
    }
    return false;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final outline = _outline(size);
    // 淡投影：贴在纸上的那一层影子
    canvas.drawPath(
      outline.shift(const Offset(0.9, 1.5)),
      Paint()..color = const Color(0x2b3a2a1d),
    );
    // 白色剪边：手账贴纸的白边
    canvas.drawPath(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4
        ..color = const Color(0xfffefaf0),
    );
    // 书本贴纸是"摊开的书"：页面留白，只描一圈彩色边（封面），一眼看得出是书
    canvas.drawPath(
      outline,
      Paint()
        ..color = shape == PaperStickerShape.book
            ? const Color(0xfffdf8ea)
            : tint,
    );
    if (shape == PaperStickerShape.book) {
      canvas.drawPath(
        outline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = tint,
      );
    }

    switch (shape) {
      case PaperStickerShape.pencil:
        _pencilDetail(canvas, size);
      case PaperStickerShape.book:
        _bookDetail(canvas, size);
      case PaperStickerShape.gear:
        _gearDetail(canvas, size);
    }
  }

  Path _pencil(Size s) {
    final w = s.width, h = s.height;
    return Path()
      ..moveTo(0, h / 2)
      ..lineTo(w * 0.18, 0)
      ..lineTo(w * 0.95, 0)
      ..lineTo(w * 0.95, h)
      ..lineTo(w * 0.18, h)
      ..close();
  }

  void _pencilDetail(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    // 笔尖木头
    canvas.drawPath(
      Path()
        ..moveTo(0, h / 2)
        ..lineTo(w * 0.18, 0)
        ..lineTo(w * 0.18, h)
        ..close(),
      Paint()..color = const Color(0xffe7cda2),
    );
    // 铅芯
    canvas.drawPath(
      Path()
        ..moveTo(0, h / 2)
        ..lineTo(w * 0.09, h * 0.24)
        ..lineTo(w * 0.09, h * 0.76)
        ..close(),
      Paint()..color = const Color(0xff4a3f36),
    );
    // 金属箍 + 橡皮
    canvas.drawRect(
      Rect.fromLTRB(w * 0.80, 0, w * 0.85, h),
      Paint()..color = const Color(0xffb9b3a8),
    );
    canvas.drawRect(
      Rect.fromLTRB(w * 0.85, 0, w * 0.95, h),
      Paint()..color = const Color(0xffefa6b1),
    );
    // 笔杆的一道高光
    canvas.drawLine(
      Offset(w * 0.2, h * 0.26),
      Offset(w * 0.79, h * 0.26),
      Paint()
        ..color = const Color(0x66fff6d8)
        ..strokeWidth = 1.4,
    );
  }

  Path _book(Size s) {
    final w = s.width, h = s.height;
    // 摊开的两页：中间书页缝略高，两侧往下垂
    return Path()
      ..moveTo(w * 0.05, h * 0.24)
      ..lineTo(w * 0.50, h * 0.11)
      ..lineTo(w * 0.95, h * 0.24)
      ..lineTo(w * 0.95, h * 0.79)
      ..lineTo(w * 0.50, h * 0.92)
      ..lineTo(w * 0.05, h * 0.79)
      ..close();
  }

  void _bookDetail(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    // 中间书页缝
    canvas.drawLine(
      Offset(w * 0.5, h * 0.13),
      Offset(w * 0.5, h * 0.90),
      Paint()
        ..color = _ink.withValues(alpha: 0.45)
        ..strokeWidth = 1.4,
    );
    // 两页上各三道淡墨线，示意写了字的行
    for (var i = 0; i < 3; i++) {
      final y = h * (0.34 + i * 0.14);
      final half = w * (0.34 - i * 0.02);
      for (final sign in const [-1.0, 1.0]) {
        final x0 = w * 0.5 + sign * w * 0.09;
        final x1 = x0 + sign * half;
        canvas.drawLine(
          Offset(x0, y),
          Offset(x1, y + 1.2),
          Paint()
            ..color = _ink.withValues(alpha: 0.22)
            ..strokeWidth = 1.0,
        );
      }
    }
  }

  Path _gear(Size s) {
    final c = Offset(s.width / 2, s.height / 2);
    final rOut = s.width * 0.47, rIn = s.width * 0.30;
    const teeth = 8;
    final step = math.pi * 2 / teeth;
    final pts = <Offset>[];
    for (var i = 0; i < teeth; i++) {
      final a = i * step;
      for (final f in const [0.0, 0.22, 0.52, 0.74]) {
        final r = (f == 0.0 || f == 0.74) ? rIn : rOut;
        pts.add(c + Offset(math.cos(a + step * f) * r, math.sin(a + step * f) * r));
      }
    }
    final p = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final o in pts.skip(1)) {
      p.lineTo(o.dx, o.dy);
    }
    p.close();
    return p;
  }

  void _gearDetail(Canvas canvas, Size s) {
    final c = Offset(s.width / 2, s.height / 2);
    canvas.drawCircle(
      c,
      s.width * 0.135,
      Paint()..color = const Color(0xfffefaf0),
    );
    canvas.drawCircle(
      c,
      s.width * 0.135,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = _ink.withValues(alpha: 0.45),
    );
    // 齿轮内的一圈痕迹
    canvas.drawCircle(
      c,
      s.width * 0.215,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = _ink.withValues(alpha: 0.22),
    );
  }

  @override
  bool shouldRepaint(_StickerPainter old) =>
      old.shape != shape || old.tint != tint;
}
