import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/api_client.dart';
import 'package:ai_companion/widgets/display_size_image.dart';

/// 相片叠配色：牛皮相册底 + 相纸白边 + 墨字 + 铅笔小注 + 朱砂印 + 红线。
/// 与房间的木头、旧纸、黄铜同一路色系；相纸是全页最白的东西，照片靠它跳出来。
class PhotoBox {
  const PhotoBox._();

  /// 相册页底（牛皮纸）。
  static const page = Color(0xffc8b28c);
  static const pageDeep = Color(0xffad966e);

  /// 相纸正面白边。
  static const photo = Color(0xfffbf7ec);

  /// 相纸背面（略黄一点，像相纸的背）。
  static const photoBack = Color(0xfff4ead4);
  static const photoEdge = Color(0x594d3c2c);
  static const shadowHard = Color(0x3d2a1c10);
  static const shadowSoft = Color(0x262a1c10);
  static const ink = Color(0xff3a2a1d);
  static const inkSoft = Color(0x8f4d3c2c);
  static const inkFaint = Color(0x6b4d3c2c);
  static const ruling = Color(0x4d4d3c2c);
  static const pencil = Color(0xff6a5846);

  /// 朱砂印。
  static const seal = Color(0xffb5382a);
  static const sealDeep = Color(0xff8e241c);

  /// 红线。
  static const thread = Color(0xffa8322b);

  /// 贴照片的半透明胶带。
  static const tape = Color(0x8fe6d6ae);
}

/// 整页牛皮相册底：渐变 + 纸纤维 + 四角压暗。
class PhotoPageBackdrop extends StatelessWidget {
  const PhotoPageBackdrop({super.key});

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(painter: _KraftPainter(), child: SizedBox.expand());
}

class _KraftPainter extends CustomPainter {
  const _KraftPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [PhotoBox.page, PhotoBox.pageDeep],
        ).createShader(rect),
    );
    // 纸纤维：固定种子，页面重建时花纹不跳。
    final random = math.Random(11);
    final fiber = Paint()..strokeWidth = 0.7;
    for (var i = 0; i < 900; i++) {
      final x = random.nextDouble() * size.width;
      final y = random.nextDouble() * size.height;
      final length = 2 + random.nextDouble() * 6;
      final slant = (random.nextDouble() - 0.5) * 0.9;
      fiber.color = random.nextBool()
          ? const Color(0x142a1c10)
          : const Color(0x1ffffbe8);
      canvas.drawLine(
        Offset(x, y),
        Offset(x + length * math.cos(slant), y + length * math.sin(slant)),
        fiber,
      );
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: Alignment.center,
          radius: 0.95,
          colors: const [Color(0x002a1c10), Color(0x002a1c10), Color(0x382a1c10)],
          stops: const [0.0, 0.62, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_KraftPainter oldDelegate) => false;
}

/// 一张拍立得：正面是头像 + 手写名字与关系，背面是编辑区。
/// [flipped] 为真时原地翻到背面；[angle] 是摆在相册里的歪斜角，翻开时自动摆正。
class Polaroid extends StatelessWidget {
  const Polaroid({
    super.key,
    required this.name,
    this.caption,
    this.note,
    this.imageUrl,
    this.assetPath,
    this.sealed = false,
    this.blank = false,
    this.angle = 0,
    this.flipped = false,
    this.onTap,
    this.back,
    this.sealMark = '对象',
    this.width = 150,
    this.taped = true,
  });

  final String name;

  /// 底边上的关系（手写一行）。
  final String? caption;

  /// 底边上的铅笔小注（关系描述，截一行）。
  final String? note;

  final String? imageUrl;

  /// 随包资源里的照片（如 assets/pets/cat.webp）；优先于 [imageUrl]。
  final String? assetPath;

  /// 是「我的对象」：绕一圈红线并盖朱砂印。
  final bool sealed;

  /// 空白相纸（还没设置对象）。
  final bool blank;

  final double angle;
  final bool flipped;
  final VoidCallback? onTap;

  /// 背面内容；为 null 时背面就是一张空相纸。
  final Widget? back;

  final String sealMark;
  final double width;

  /// 顶上那截胶带；挂在绳子上时换成小木夹。
  final bool taped;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: flipped ? 1 : 0),
      duration: still ? Duration.zero : const Duration(milliseconds: 420),
      curve: Curves.easeInOutCubic,
      builder: (context, t, _) {
        final lift = Curves.easeOutCubic.transform(t);
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0011)
            ..rotateY(t * math.pi)
            ..rotateZ(angle * (1 - lift)),
          child: t < 0.5
              ? _front(context)
              : Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()..rotateY(math.pi),
                  child: _backSide(context),
                ),
        );
      },
    );
  }

  Widget _front(BuildContext context) {
    final photo = SizedBox(
      width: width,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
            decoration: BoxDecoration(
              color: PhotoBox.photo,
              borderRadius: BorderRadius.circular(2),
              border: Border.all(color: PhotoBox.photoEdge, width: 0.7),
              boxShadow: const [
                BoxShadow(
                  color: PhotoBox.shadowHard,
                  offset: Offset(0, 2.5),
                  blurRadius: 0,
                ),
                BoxShadow(
                  color: PhotoBox.shadowSoft,
                  offset: Offset(0, 8),
                  blurRadius: 14,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(aspectRatio: 1, child: _photoArea(context)),
                const SizedBox(height: 8),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                    color: PhotoBox.ink,
                  ),
                ),
                if (caption != null && caption!.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    caption!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      letterSpacing: 0.3,
                      color: PhotoBox.inkSoft,
                    ),
                  ),
                ],
                if (note != null && note!.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Padding(
                    // 盖了印的那张，末行让出右下角给朱砂印。
                    padding: EdgeInsets.only(right: sealed ? 28 : 0),
                    child: Text(
                      note!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: PhotoBox.pencil,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // 顶上压一小截胶带。
          if (taped)
            Positioned(
              top: -7,
              left: width / 2 - 23,
              child: IgnorePointer(
                child: Transform.rotate(
                  angle: -0.06,
                  child: Container(
                    width: 46,
                    height: 15,
                    decoration: BoxDecoration(
                      color: PhotoBox.tape,
                      border: Border.all(color: const Color(0x334d3c2c), width: 0.5),
                    ),
                  ),
                ),
              ),
            ),
          if (sealed) ...[
            // 红线：绕相纸一圈，在左边打个小结。
            Positioned(
              left: -3,
              right: -3,
              top: 8 + (width - 16) + 3,
              child: IgnorePointer(
                child: Container(height: 1.6, color: PhotoBox.thread),
              ),
            ),
            Positioned(
              left: -5,
              top: 8 + (width - 16) + 0.4,
              child: IgnorePointer(
                child: Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: const BoxDecoration(
                    color: PhotoBox.thread,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 5,
              bottom: 6,
              child: IgnorePointer(child: SealMark(label: sealMark, size: 25)),
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return photo;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: photo,
    );
  }

  Widget _photoArea(BuildContext context) {
    final url = imageUrl;
    if (blank) {
      return Container(
        color: const Color(0xfff1ebdc),
        alignment: Alignment.center,
        child: Text(
          name,
          style: const TextStyle(
            fontSize: 15,
            letterSpacing: 1.2,
            color: PhotoBox.pencil,
          ),
        ),
      );
    }
    final asset = assetPath;
    if (asset != null && asset.isNotEmpty) {
      return Image.asset(
        asset,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _initial(),
      );
    }
    if (url != null && url.isNotEmpty) {
      return displayNetworkImage(
        ApiClient().resolveUrl(url),
        context: context, displaySize: width,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _initial(),
      );
    }
    return _initial();
  }

  Widget _initial() => Container(
        color: const Color(0xffe9dfc9),
        alignment: Alignment.center,
        child: Text(
          name.isNotEmpty ? name.characters.first : 'AI',
          style: const TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w600,
            color: PhotoBox.inkSoft,
          ),
        ),
      );

  Widget _backSide(BuildContext context) {
    final content = back;
    return Container(
      width: width,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: PhotoBox.photoBack,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: PhotoBox.photoEdge, width: 0.7),
        boxShadow: const [
          BoxShadow(
            color: PhotoBox.shadowHard,
            offset: Offset(0, 3),
            blurRadius: 0,
          ),
          BoxShadow(
            color: PhotoBox.shadowSoft,
            offset: Offset(0, 12),
            blurRadius: 22,
          ),
        ],
      ),
      child: content ?? const SizedBox(height: 60),
    );
  }
}

/// 朱砂小印：红底白字，略歪。
class SealMark extends StatelessWidget {
  const SealMark({super.key, required this.label, this.size = 26});

  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: -0.14,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: PhotoBox.seal,
          borderRadius: BorderRadius.circular(3),
          boxShadow: const [
            BoxShadow(color: Color(0x402a1c10), offset: Offset(0, 1), blurRadius: 1.5),
          ],
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: size * 0.34,
            height: 1.05,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            color: const Color(0xfffdf3e2),
          ),
        ),
      ),
    );
  }
}

/// 关系纸签：没选中是虚线边的空白签，选中后被盖上朱砂印。
class RelationSlip extends StatelessWidget {
  const RelationSlip({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.accents = false,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  /// 「我的对象」那一枚用红线色，别于普通关系签。
  final bool accents;

  @override
  Widget build(BuildContext context) {
    final mark = accents ? PhotoBox.thread : PhotoBox.seal;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? PhotoBox.photo : const Color(0xfff8f1de),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: selected ? mark : PhotoBox.ruling,
              width: selected ? 1.4 : 0.9,
            ),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: PhotoBox.shadowSoft,
                      offset: Offset(0, 1.5),
                      blurRadius: 3,
                    ),
                  ]
                : const [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(right: 5),
                  decoration: BoxDecoration(color: mark, shape: BoxShape.circle),
                ),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  letterSpacing: 0.4,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? mark : PhotoBox.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 铅笔横线格：关系描述写在上面。
class PencilLinesField extends StatelessWidget {
  const PencilLinesField({
    super.key,
    required this.controller,
    this.hintText,
    this.lines = 3,
  });

  final TextEditingController controller;
  final String? hintText;
  final int lines;

  @override
  Widget build(BuildContext context) {
    const lineHeight = 24.0;
    return SizedBox(
      height: lineHeight * lines + 8,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _PencilLinesPainter(lines: lines, lineHeight: lineHeight),
            ),
          ),
          TextField(
            controller: controller,
            maxLines: lines,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(
              fontSize: 13.5,
              height: lineHeight / 13.5,
              letterSpacing: 0.3,
              color: PhotoBox.pencil,
            ),
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.only(top: 2, left: 2, right: 2),
              hintText: hintText,
              hintStyle: const TextStyle(
                fontSize: 13,
                height: lineHeight / 13,
                color: PhotoBox.inkFaint,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PencilLinesPainter extends CustomPainter {
  const _PencilLinesPainter({required this.lines, required this.lineHeight});

  final int lines;
  final double lineHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = PhotoBox.ruling
      ..strokeWidth = 1;
    for (var i = 1; i <= lines; i++) {
      final y = i * lineHeight + 3.5;
      for (double x = 0; x < size.width; x += 7) {
        canvas.drawLine(Offset(x, y), Offset(x + 4, y), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_PencilLinesPainter oldDelegate) => false;
}

/// 火漆印章：盖下去即保存。
class WaxSealButton extends StatefulWidget {
  const WaxSealButton({
    super.key,
    required this.label,
    this.onStamped,
    this.busy = false,
    this.size = 58,
  });

  final String label;
  final VoidCallback? onStamped;
  final bool busy;
  final double size;

  @override
  State<WaxSealButton> createState() => _WaxSealButtonState();
}

class _WaxSealButtonState extends State<WaxSealButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 170),
  );

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  Future<void> _stamp() async {
    if (widget.busy || widget.onStamped == null) return;
    if (!MediaQuery.disableAnimationsOf(context)) {
      await _press.forward(from: 0);
    }
    widget.onStamped?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _stamp,
        child: AnimatedBuilder(
          animation: _press,
          builder: (context, _) {
            // 落章：先抬起再压实。
            final scale = 1 + 0.2 * (1 - _press.value);
            return Transform.scale(
              scale: scale,
              child: Opacity(
                opacity: widget.busy ? 0.55 : 1,
                child: SizedBox(
                  width: widget.size,
                  height: widget.size,
                  child: CustomPaint(
                    painter: _WaxSealPainter(label: widget.label),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _WaxSealPainter extends CustomPainter {
  const _WaxSealPainter({required this.label});

  final String label;

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.width;
    final c = Offset(d / 2, d / 2);
    final r = d / 2 - 2;
    // 火漆边缘不规整：十二个控制点各偏一点。
    final blob = Path();
    for (var i = 0; i <= 24; i++) {
      final a = i / 24 * math.pi * 2;
      final wobble = 1 + 0.045 * math.sin(a * 5 + 0.7) + 0.03 * math.cos(a * 9);
      final p = c + Offset(math.cos(a), math.sin(a)) * r * wobble;
      if (i == 0) {
        blob.moveTo(p.dx, p.dy);
      } else {
        blob.lineTo(p.dx, p.dy);
      }
    }
    blob.close();
    canvas.drawPath(
      blob.shift(const Offset(0.8, 1.6)),
      Paint()..color = const Color(0x4d2a1c10),
    );
    canvas.drawPath(
      blob,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.4),
          radius: 1.05,
          colors: const [Color(0xffcf4a3a), PhotoBox.seal, PhotoBox.sealDeep],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawCircle(
      c,
      r * 0.70,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = const Color(0x66fdf3e2),
    );
    final text = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: d * 0.2,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: const Color(0xe6fdf3e2),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, c - Offset(text.width / 2, text.height / 2));
  }

  @override
  bool shouldRepaint(_WaxSealPainter oldDelegate) => oldDelegate.label != label;
}

/// 铅笔小注：页面上的说明字。
class PencilNote extends StatelessWidget {
  const PencilNote({super.key, required this.text, this.align = TextAlign.center});

  final String text;
  final TextAlign align;

  @override
  Widget build(BuildContext context) => Text(
        text,
        textAlign: align,
        style: const TextStyle(
          fontSize: 11.5,
          height: 1.5,
          letterSpacing: 0.3,
          color: PhotoBox.pencil,
        ),
      );
}

/// 绳子在屏幕 x 处垂下去多少：两头高、中间垂。
double ropeSagAt(double x, double span, double sag) {
  final u = (x - span / 2) / (span / 2);
  return sag * (1 - (u * u).clamp(0.0, 1.6));
}

/// 一条横跨屏幕的麻绳弧线。绳子本身固定不动，照片沿着它滑。
class RopeArc extends StatelessWidget {
  const RopeArc({
    super.key,
    required this.span,
    required this.sag,
    this.overhang = 240,
  });

  /// 绳子总长（比屏幕宽，两头伸出屏幕外）。
  final double span;

  /// 中间下垂多少。
  final double sag;

  /// 往屏幕外多画一截，绳子看着像没到头。
  final double overhang;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(span + overhang * 2, sag + 8),
        painter: _RopePainter(span: span, sag: sag, overhang: overhang),
      );
}

class _RopePainter extends CustomPainter {
  const _RopePainter({
    required this.span,
    required this.sag,
    required this.overhang,
  });

  final double span;
  final double sag;
  final double overhang;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    var first = true;
    for (var x = -overhang; x <= span + overhang; x += 10) {
      final y = 3 + ropeSagAt(x, span, sag);
      if (first) {
        path.moveTo(x + overhang, y);
        first = false;
      } else {
        path.lineTo(x + overhang, y);
      }
    }
    // 压在房间上的影子。
    canvas.drawPath(
      path.shift(const Offset(0, 2.4)),
      Paint()
        ..color = const Color(0x402a1c10)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
    // 麻绳本体。
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xffbda071)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round,
    );
    // 拧股的斜纹：每隔几像素一道短斜线。
    final twist = Paint()
      ..color = const Color(0xff8d7447)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    for (var x = -overhang; x <= span + overhang; x += 5) {
      final y = 3 + ropeSagAt(x, span, sag);
      canvas.drawLine(
        Offset(x + overhang - 1.4, y - 1.2),
        Offset(x + overhang + 1.4, y + 1.2),
        twist,
      );
    }
  }

  @override
  bool shouldRepaint(_RopePainter oldDelegate) =>
      oldDelegate.span != span || oldDelegate.sag != sag;
}

/// 小木夹：骑在绳子上，夹住照片顶边。
class Clothespin extends StatelessWidget {
  const Clothespin({super.key, this.height = 24});

  final double height;

  Widget _bar() => Container(
        decoration: BoxDecoration(
          color: const Color(0xffc9a677),
          borderRadius: BorderRadius.circular(1.2),
          border: Border.all(color: const Color(0x554d3c2c), width: 0.5),
          boxShadow: const [
            BoxShadow(color: Color(0x332a1c10), offset: Offset(0.6, 1.2)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 9.5,
        height: height,
        child: Stack(
          children: [
            Positioned(left: 0, top: 0, bottom: 0, width: 3.8, child: _bar()),
            Positioned(right: 0, top: 0, bottom: 0, width: 3.8, child: _bar()),
            // 黄铜弹簧。
            Positioned(
              left: 1.4,
              right: 1.4,
              top: height * 0.34,
              height: 3.2,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xffa8873f),
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
          ],
        ),
      );
}
