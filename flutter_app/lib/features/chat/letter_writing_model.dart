import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

typedef _Point = (double, double, double);
typedef _Face = (_Point, _Point, _Point, Color);

/// Small software renderer for the letter props. Geometry and normals are
/// projected at paint time so it layers over both the scene and Flutter paper.
class LetterWritingModel extends CustomPainter {
  const LetterWritingModel({required this.inkBottle, required this.enabled});
  final bool inkBottle, enabled;

  static final _bottle = _buildBottle();
  static final _quill = _buildQuill();

  static List<_Face> _buildBottle() {
    // 半透明玻璃壳＋更深的墨液＋液面；按面平均深度排序后自然分层。
    const glass = Color(0xb21b353b);
    const lip = Color(0xff718f90);
    const cork = Color(0xffad8157);
    const ink = Color(0xff0d2026);
    final faces = <_Face>[];
    _lathe(
        faces,
        [
          (.59, -.66),
          (.73, -.57),
          (.73, .13),
          (.49, .35),
          (.27, .39),
          (.27, .57),
          (.32, .60),
          (.32, .69),
          (.23, .71),
        ],
        glass,
        sides: 16,
        band: lip);
    // 墨液只占瓶身下段，透过玻璃壳能看出深浅差异。
    _lathe(faces, [
      (.50, -.62),
      (.65, -.54),
      (.65, .08),
      (.43, .29),
      (.22, .32),
    ], ink, sides: 14);
    _lathe(faces, [(0, .085), (.62, .085), (.62, .102), (0, .102)],
        const Color(0x99556e70), sides: 16);
    _lathe(faces, [(.21, .60), (.24, .76), (.20, .84), (0, .84)], cork,
        sides: 14);
    // 木塞上的两道浅纹，避免看起来像一块纯色圆柱。
    _lathe(faces, [(.239, .675), (.245, .690), (.239, .705)],
        const Color(0xff8c6743), sides: 14);
    // 瓶身两道细高光：一道长、一道短，读得出玻璃而不是磨砂块。
    _quad(faces, (-.31, -.40, .665), (-.245, -.40, .69),
        (-.20, .18, .69), (-.265, .18, .665), const Color(0x66e8f0ea));
    _quad(faces, (.26, -.20, .665), (.30, -.20, .68),
        (.30, .04, .68), (.26, .04, .665), const Color(0x44d6e4e2));
    return faces;
  }

  static void _lathe(
      List<_Face> faces, List<(double, double)> profile, Color color,
      {required int sides, Color? band}) {
    _Point ring(int i, int side) {
      final (radius, height) = profile[i];
      final angle = side * 2 * math.pi / sides;
      return (radius * math.sin(angle), height, radius * math.cos(angle));
    }

    for (var i = 0; i < profile.length - 1; i++) {
      for (var s = 0; s < sides; s++) {
        _quad(faces, ring(i, s), ring(i, s + 1), ring(i + 1, s + 1),
            ring(i + 1, s), i == 6 && band != null ? band : color);
      }
    }
  }

  static List<_Face> _buildQuill() {
    final faces = <_Face>[];
    _lathe(faces, [(0, -1.0), (.022, -.91), (.024, -.79)],
        const Color(0xff735432), sides: 10);
    _lathe(faces, [(.024, -.79), (.027, -.58), (.018, .12),
        (.009, .82), (0, 1.0)], const Color(0xffffefd0), sides: 10);

    // Narrow leading vane, wider trailing vane. Each barb curves up to
    // its neighbour except where the edge parts naturally.
    for (final side in [-1, 1]) {
      final wide = side > 0;
      _Point point(double i, double u) {
        final t = i / 48;
        final root = -.57 + 1.57 * t;
        final taper = math.pow(math.sin(math.pi * t), .54).toDouble();
        final cut = wide ? [6, 14, 25, 33, 43] : [9, 30, 46];
        final split = cut.contains(i.floor()) ? .36 : 0.0;
        final spread = (wide ? .213 : .078) * taper *
            (1 - split * u * u + .043 * math.sin(i * 3.7));
        return (side * (.009 * (1 - t) + u * spread),
          root + (wide ? .195 : .125) * u * (1 - t) -
              split * u * u * .065,
          .016 * (1 - t) + .026 * taper * math.sin(u * math.pi) -
              .028 * u * u);
      }
      for (var i = 0; i < 48; i++) {
        final j = i.toDouble();
        for (final a in [0.0, .5]) {
          final b = a + .5;
          final pearl = Color.lerp(const Color(0xffe2dcd1),
              const Color(0xfffffefa), .65 + .33 * math.sin(i * 2.3))!;
          _quad(faces, point(j,a), point(j,b), point(j+1,b), point(j+1,a), pearl);
        }
      }
      for (var i = 0; i < 6; i++) {
        final y = -.67 + i * .022;
        final w = side * (.052 + .034 * math.sin(i * 2.1));
        _quad(faces, (0.0,y,.01), (w,y+.035,.012),
            (w*1.12,y+.056,.0), (0.0,y+.014,.01), const Color(0xfffaf4e8));
      }
    }
    return faces;
  }

  static void _quad(
      List<_Face> faces, _Point a, _Point b, _Point c, _Point d, Color color) {
    faces.add((a, b, c, color));
    faces.add((a, c, d, color));
  }

  static final _projectedBottle = _projectFaces(true);
  static final _projectedQuill = _projectFaces(false);

  static List<_Face> _projectFaces(bool inkBottle) {
    final faces = inkBottle ? _bottle : _quill;
    final yaw = inkBottle ? .34 : -.28;
    final pitch = inkBottle ? .36 : .24;
    final roll = inkBottle ? -.08 : -.27;
    _Point project(_Point v) {
      final (x, y, z) = v;
      final hx = x * math.cos(yaw) + z * math.sin(yaw);
      final hz = z * math.cos(yaw) - x * math.sin(yaw);
      final vy = y * math.cos(pitch) - hz * math.sin(pitch);
      return (
        hx * math.cos(roll) - vy * math.sin(roll),
        hx * math.sin(roll) + vy * math.cos(roll),
        y * math.sin(pitch) + hz * math.cos(pitch),
      );
    }

    return [
      for (final (a, b, c, color) in faces)
        (project(a), project(b), project(c), color),
    ]..sort((a, b) =>
        (a.$1.$3 + a.$2.$3 + a.$3.$3).compareTo(b.$1.$3 + b.$2.$3 + b.$3.$3));
  }

  static bool contains(Offset point, Size size, bool inkBottle) {
    final scale = size.shortestSide * .46;
    if (scale <= 0) return false;
    final p = (point - size.center(Offset.zero)) / scale;
    double side(_Point a, _Point b) =>
        (b.$1-a.$1)*(-p.dy-a.$2) - (b.$2-a.$2)*(p.dx-a.$1);
    // A narrow nib should still catch a fingertip just beside its silhouette.
    final tolerance = (inkBottle ? 3 : 10) / scale;
    bool nearEdge(_Point a, _Point b) {
      final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
      final lengthSquared = dx * dx + dy * dy;
      final x = p.dx - a.$1, y = -p.dy - a.$2;
      final t = lengthSquared == 0 ? 0.0 :
          ((x * dx + y * dy) / lengthSquared).clamp(0.0, 1.0);
      return math.pow(x - t * dx, 2) + math.pow(y - t * dy, 2) <= tolerance * tolerance;
    }
    for (final (a, b, c, _) in inkBottle ? _projectedBottle : _projectedQuill) {
      if (nearEdge(a, b) || nearEdge(b, c) || nearEdge(c, a)) return true;
      final ab = side(a,b), bc = side(b,c), ca = side(c,a);
      if ((ab+bc+ca).abs() < 1e-9) continue;
      if ((ab >= 0 && bc >= 0 && ca >= 0) || (ab <= 0 && bc <= 0 && ca <= 0)) return true;
    }
    return false;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final projected = inkBottle ? _projectedBottle : _projectedQuill;
    final scale = size.shortestSide * .46;
    final center = size.center(Offset.zero);
    Offset pixel(_Point p) => center + Offset(p.$1, -p.$2) * scale;
    final brush = Paint();
    if (inkBottle) {
      canvas.drawOval(
        Rect.fromCenter(
          center: center + Offset(scale * .17, scale * .68),
          width: scale * 1.52,
          height: scale * .4,
        ),
        Paint()
          ..color = const Color(0x69433023)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
    }
    if (!inkBottle) {
      final silhouette = Path()..fillType = PathFillType.nonZero;
      for (final (a,b,c,_) in projected) {
        final p = pixel(a), q = pixel(b), r = pixel(c);
        silhouette.addPolygon([p,q,r],true);
      }
      canvas.drawShadow(silhouette, const Color(0x99533b23), 2, false);
      brush.strokeWidth = .42;
      brush.style = PaintingStyle.stroke;
      canvas.drawPath(silhouette, brush..color = const Color(0xffddd5c6));
      brush.style = PaintingStyle.fill;
    }
    for (final (a, b, c, color) in projected) {
      final ux = b.$1 - a.$1, uy = b.$2 - a.$2, uz = b.$3 - a.$3;
      final vx = c.$1 - a.$1, vy = c.$2 - a.$2, vz = c.$3 - a.$3;
      final nx = uy * vz - uz * vy,
          ny = uz * vx - ux * vz,
          nz = ux * vy - uy * vx;
      final norm = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (norm < 1e-7) continue;
      final light = ((-.48 * nx + .53 * ny + .70 * nz) / norm).abs();
      final shade = Color.lerp(
          inkBottle ? const Color(0xff11191c) : const Color(0xff735030),
          color,
          inkBottle ? .38 + .62 * light : .78 + .22 * light)!;
      brush.color = enabled
          ? shade
          : Color.lerp(shade, const Color(0xffc5ad90), inkBottle ? .57 : .16)!;
      final pa = pixel(a), pb = pixel(b), pc = pixel(c);
      canvas.drawPath(
          Path()
            ..moveTo(pa.dx, pa.dy)
            ..lineTo(pb.dx, pb.dy)
            ..lineTo(pc.dx, pc.dy)
            ..close(),
          brush);
    }
  }

  @override
  bool shouldRepaint(LetterWritingModel oldDelegate) =>
      inkBottle != oldDelegate.inkBottle || enabled != oldDelegate.enabled;
}

/// Limit pointer events to the projected metal, glass or feather surfaces.
class WritingToolTarget extends SingleChildRenderObjectWidget {
  const WritingToolTarget({super.key, required this.inkBottle, required super.child});
  final bool inkBottle;

  @override
  RenderObject createRenderObject(BuildContext context) => _WritingTargetBox(inkBottle);

  @override
  void updateRenderObject(BuildContext context, covariant RenderProxyBox renderObject) {
    (renderObject as _WritingTargetBox).inkBottle = inkBottle;
  }
}

class _WritingTargetBox extends RenderProxyBox {
  _WritingTargetBox(this.inkBottle);
  bool inkBottle;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      LetterWritingModel.contains(position, size, inkBottle) && super.hitTest(result, position: position);
}
