// F7-c-5（2026-09-01）自 features/weave/weave_scene_view.dart 拆分迁入；逻辑逐字节保持。
// 2026-12-09 星群化：节点由「圆角标签 pill」改为发光恒星（核 + 光晕 + 十字星芒），
// 连线改为星座式细冰线；标题默认不显，仅选中节点在星侧出字。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:ai_companion/theme/tokens.dart';
import 'package:ai_companion/utils/sphere_projection.dart';
import 'package:ai_companion/features/weave/weave_scene_controller.dart';
import 'package:ai_companion/features/weave/weave_card_texture.dart';


class WeaveCanvasPainter extends CustomPainter {
  final List<WeaveNodeProjection> nodes;
  final List<WeaveBubbleProjection> bubbles;
  final List<WeaveSceneEdge> edges;
  final double jitterT;

  /// 仅该 id 的恒星在星侧显示标题（点开显名）；其余节点不出字。
  final int? selectedId;

  WeaveCanvasPainter({
    required this.nodes,
    required this.bubbles,
    required this.edges,
    required this.jitterT,
    this.selectedId,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (nodes.isEmpty && bubbles.isEmpty) return;
    final byId = {for (final l in nodes) l.node.id: l};
    final highDensity = edges.length > 100;

    // 连线（最底层）：两端均可见才画，按两端深度淡化；星群式细冰线。
    for (final e in edges) {
      final a = byId[e.source];
      final b = byId[e.target];
      if (a == null || b == null) continue;
      final base = edgeAlpha(a.depthNorm, b.depthNorm, e.strength);
      // 高密度时弱边大幅衰减
      final factor = (highDensity && e.strength < 0.5) ? 0.35 : 1.0;
      final alpha = (base * factor).clamp(0.0, 1.0);
      if (alpha <= 0.01) continue;
      canvas.drawLine(
        Offset(a.x, a.y),
        Offset(b.x, b.y),
        Paint()
          ..color = const Color(0xFFDCE8FF).withValues(alpha: alpha)
          ..strokeWidth = 1.0,
      );
    }

    // 汇总绘制单元：远处先画（depth 升序）→ 前端置于最上层（画家算法）
    final draws = <({double depth, WeaveNodeProjection? node,
        WeaveBubbleProjection? bubble})>[
      for (final n in nodes) (depth: n.depth, node: n, bubble: null),
      for (final b in bubbles) (depth: b.depth, node: null, bubble: b),
    ]..sort((x, y) => x.depth.compareTo(y.depth));
    for (final d in draws) {
      if (d.node != null) {
        _drawNode(canvas, d.node!);
      } else {
        _drawBubble(canvas, d.bubble!);
      }
    }
  }

  void _drawNode(Canvas canvas, WeaveNodeProjection l) {
    final s = clampScale(l.scale); // 缩放钳制，避免近端过大/远端过小
    final opacity = nodeDepthOpacity(l.depth); // 近=实、远=虚；z<0 淡化
    final jx = jitterOffset(jitterT, l.node.id.toDouble(),
        amplitude: 2.0, freq: 2.2);
    final jy = jitterOffset(
      jitterT,
      l.node.id.toDouble() * 1.7 + 0.3,
      amplitude: 1.4,
      freq: 2.6,
    );
    final x = l.x + jx;
    final y = l.y + jy;

    final selected = l.node.id == selectedId;
    final color = weaveNodeColor(l.node);
    final hot = l.node.hotTags.isNotEmpty;
    final imp = l.node.importance.clamp(0.0, 1.0);
    final coreR = (6.2 + imp * 3.4 + (hot ? 1.4 : 0)) * s * (selected ? 1.25 : 1.0);

    // 光晕：径向渐变恒星色，外柔内亮。
    final haloR = coreR * 2.8;
    canvas.drawCircle(
      Offset(x, y),
      haloR,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(x, y),
          haloR,
          [
            color.withValues(alpha: 0.20 * opacity),
            color.withValues(alpha: 0.0),
          ],
        ),
    );

    // 十字星芒（水平 + 垂直），弱透明度。
    final rayPaint = Paint()
      ..color = color.withValues(alpha: 0.26 * opacity)
      ..strokeWidth = 1.0 * s;
    final ray = coreR * 2.1;
    canvas.drawLine(Offset(x - ray, y), Offset(x + ray, y), rayPaint);
    canvas.drawLine(Offset(x, y - ray), Offset(x, y + ray), rayPaint);

    // 星核：恒星色底 + 中心白热点。
    canvas.drawCircle(
      Offset(x, y),
      coreR,
      Paint()..color = color.withValues(alpha: opacity),
    );
    canvas.drawCircle(
      Offset(x, y),
      coreR * 0.55,
      Paint()..color = Colors.white.withValues(alpha: 0.85 * opacity),
    );

    // 选中星：星侧出标题（无 pill 底），其余节点不显名。
    if (selected) {
      final title = l.node.title.length > 5
          ? '${l.node.title.substring(0, 5)}…'
          : l.node.title;
      final tp = TextPainter(
        text: TextSpan(
          text: title,
          style: TextStyle(
            fontSize: 10.5 * s,
            fontWeight: FontWeight.w600,
            color: AppColors.white.withValues(alpha: opacity),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + coreR + 6.0 * s, y - tp.height / 2));
    }
  }

  void _drawBubble(Canvas canvas, WeaveBubbleProjection b) {
    final s = clampScale(b.scale);
    final opacity = nodeDepthOpacity(b.depth);
    final jx = jitterOffset(jitterT, b.clusterId.toDouble(),
        amplitude: 1.6, freq: 2.2);
    final jy = jitterOffset(
      jitterT,
      b.clusterId.toDouble() * 1.7 + 0.3,
      amplitude: 1.2,
      freq: 2.6,
    );
    final x = b.x + jx;
    final y = b.y + jy;
    final color = kWeavePalette[b.clusterId % kWeavePalette.length];
    // 泡半径随成员数单调增大（对数，避免极端）
    final r = (16.0 + 4.0 * math.log(b.members.length + 1.0)) * s;
    if (!b.collapsed) {
      // 展开态：淡环，可点按收起（成员节点由 _drawNode 绘制在最上层）
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..color = color.withValues(alpha: 0.18 * opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1 * s,
      );
      return;
    }
    // 收起态：主星柔光 + 成员数标签
    canvas.drawCircle(
      Offset(x, y),
      r,
      Paint()..color = color.withValues(alpha: 0.26 * opacity),
    );
    canvas.drawCircle(
      Offset(x, y),
      r,
      Paint()
        ..color = color.withValues(alpha: 0.9 * opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0 * s,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: '${b.members.length}',
        style: TextStyle(
          fontSize: 12.0 * s,
          fontWeight: FontWeight.w700,
          color: AppColors.white.withValues(alpha: opacity),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(x - tp.width / 2, y - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant WeaveCanvasPainter oldDelegate) => true;
}

// ───────────────────────────── 3D 视图（P1） ─────────────────────────────

/// 3D → 2.5D 降级的原因（2026-08-24 织网 3D P3，C.降级体验）：用于 SnackBar 给用户带上
/// 具体原因，方便真机反馈定位。一次性降级（不抖动），原因只决定文案。
