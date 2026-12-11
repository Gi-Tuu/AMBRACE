import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../widgets/photo_stack.dart';

/// 空岛树上的像素语言气泡。
///
/// 收起时一颗方块气泡写着当前语言；点一下纵向拉开到三行高度，列表可上下
/// 滑动浏览（以后再加语言直接往 [options] 里补），点选一项即更新语言并收回。
class IslandLangBubble extends StatelessWidget {
  const IslandLangBubble({
    super.key,
    required this.rect,
    required this.currentCode,
    required this.options,
    required this.expanded,
    required this.onToggle,
    required this.onSelect,
  });

  /// 收起态气泡在屏幕上的矩形（场景按树冠投影上报）。
  final Rect rect;
  final String currentCode;
  final List<(String code, String label)> options;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<String> onSelect;

  static const double _rowHeight = 44;

  @override
  Widget build(BuildContext context) {
    final currentLabel = options
        .firstWhere((o) => o.$1 == currentCode,
            orElse: () => (currentCode, currentCode))
        .$2;
    final expandedHeight = _rowHeight * 3 + 16;
    final height = expanded ? expandedHeight : rect.height;
    final top = math.max(8.0, rect.bottom - height);
    return Positioned(
      left: rect.left,
      top: top,
      width: rect.width,
      height: height,
      child: Stack(fit: StackFit.expand, children: [
        // The room iframe otherwise receives the browser pointer before Flutter.
        if (kIsWeb)
          HtmlElementView.fromTagName(tagName: 'div', isVisible: false),
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: ShapeDecoration(
            color: PhotoBox.photoBack,
            shape: const _PixelBubbleShape(),
            shadows: const [
              BoxShadow(
                  color: PhotoBox.shadowHard,
                  blurRadius: 0,
                  offset: Offset(4, 4)),
            ],
          ),
          child: expanded
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: options.length,
                    separatorBuilder: (_, __) =>
                        Divider(height: 1, color: PhotoBox.ruling),
                    itemBuilder: (context, i) {
                      final (code, label) = options[i];
                      final selected = code == currentCode;
                      return SizedBox(
                        height: _rowHeight,
                        child: InkWell(
                          onTap: () => onSelect(code),
                          child: Row(children: [
                            _Dot(active: selected),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: PhotoBox.ink,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ]),
                        ),
                      );
                    },
                  ),
                )
              : InkWell(
                  onTap: onToggle,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      _Dot(active: true),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          currentLabel,
                          style: const TextStyle(
                            fontSize: 15,
                            color: PhotoBox.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const _PixelChevron(),
                    ]),
                  ),
                ),
        ),
      ]),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.active});
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: active ? PhotoBox.seal : Colors.transparent,
        border: Border.all(color: PhotoBox.ink, width: 2),
      ),
    );
  }
}

/// 像素风下拉箭头：三个方块拼成的 V。
class _PixelChevron extends StatelessWidget {
  const _PixelChevron();

  @override
  Widget build(BuildContext context) {
    Widget px() => Container(width: 4, height: 4, color: PhotoBox.pencil);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          px(),
          const SizedBox(width: 4),
          px(),
        ]),
        const SizedBox(height: 4),
        px(),
      ],
    );
  }
}

/// 像素方块气泡：四角三级台阶切角 + 底边朝下的两级方块尾巴。
class _PixelBubbleShape extends ShapeBorder {
  const _PixelBubbleShape();

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const s = 4.0; // 一格像素
    final l = rect.left, r = rect.right, t = rect.top, b = rect.bottom;
    final cx = rect.center.dx;
    final p = Path()..moveTo(l + s * 3, t);
    // 上边 + 右上角台阶
    p
      ..lineTo(r - s * 3, t)
      ..lineTo(r - s * 3, t + s)
      ..lineTo(r - s * 2, t + s)
      ..lineTo(r - s * 2, t + s * 2)
      ..lineTo(r - s, t + s * 2)
      ..lineTo(r - s, t + s * 3)
      ..lineTo(r, t + s * 3)
      // 右边 + 右下角台阶
      ..lineTo(r, b - s * 3)
      ..lineTo(r - s, b - s * 3)
      ..lineTo(r - s, b - s * 2)
      ..lineTo(r - s * 2, b - s * 2)
      ..lineTo(r - s * 2, b - s)
      ..lineTo(r - s * 3, b - s)
      ..lineTo(r - s * 3, b)
      // 底边右段 + 朝下的方块尾巴
      ..lineTo(cx + s * 2, b)
      ..lineTo(cx + s * 2, b + s * 2)
      ..lineTo(cx + s, b + s * 2)
      ..lineTo(cx + s, b + s * 3)
      ..lineTo(cx - s, b + s * 3)
      ..lineTo(cx - s, b + s * 2)
      ..lineTo(cx - s * 2, b + s * 2)
      ..lineTo(cx - s * 2, b)
      // 底边左段 + 左下角台阶
      ..lineTo(l + s * 3, b)
      ..lineTo(l + s * 3, b - s)
      ..lineTo(l + s * 2, b - s)
      ..lineTo(l + s * 2, b - s * 2)
      ..lineTo(l + s, b - s * 2)
      ..lineTo(l + s, b - s * 3)
      ..lineTo(l, b - s * 3)
      // 左边 + 左上角台阶
      ..lineTo(l, t + s * 3)
      ..lineTo(l + s, t + s * 3)
      ..lineTo(l + s, t + s * 2)
      ..lineTo(l + s * 2, t + s * 2)
      ..lineTo(l + s * 2, t + s)
      ..lineTo(l + s * 3, t + s)
      ..close();
    return p;
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final paint = Paint()
      ..color = PhotoBox.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawPath(getOuterPath(rect, textDirection: textDirection), paint);
  }

  @override
  ShapeBorder scale(double t) => this;
}
