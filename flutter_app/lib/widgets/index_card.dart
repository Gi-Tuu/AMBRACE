import 'package:flutter/material.dart';

/// 档案卡盒配色：牛皮盒内壁 + 硬卡纸 + 标签耳 + 卡面墨线 + 黄铜扣。
/// 与读信纸条、房间木头同一套色系，但卡纸比信纸更白更硬，区别于「一张纸」。
class CardBox {
  const CardBox._();

  /// 盒内壁（页面底色）。
  static const box = Color(0xffe0cfa8);

  /// 卡纸本体。
  static const card = Color(0xfffbf6e8);

  /// 便签（二级项展开时夹在卡里的浅黄纸）。
  static const slip = Color(0xfff6e9c4);

  static const cardEdge = Color(0x594d3c2c);
  static const cardThick = Color(0x384d3c2c);
  static const shadowHard = Color(0x3d2a1c10);
  static const shadowSoft = Color(0x1f2a1c10);
  static const ink = Color(0xff3a2a1d);
  static const inkSoft = Color(0x8f4d3c2c);
  static const inkFaint = Color(0x6b4d3c2c);
  static const ruling = Color(0x4d4d3c2c);
  static const brass = Color(0xffc9974b);
  static const brassOff = Color(0xff95846e);
}

/// 卡面压痕：一条虚线，代替通栏细线。
class CardRuling extends StatelessWidget {
  const CardRuling({super.key, this.indent = 56});

  final double indent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: indent, right: 16),
      child: const SizedBox(
        height: 1,
        width: double.infinity,
        child: CustomPaint(painter: _RulingPainter()),
      ),
    );
  }
}

class _RulingPainter extends CustomPainter {
  const _RulingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = CardBox.ruling
      ..strokeWidth = 1;
    const dash = 5.0, gap = 4.0;
    for (double x = 0; x < size.width; x += dash + gap) {
      canvas.drawLine(Offset(x, 0.5), Offset(x + dash, 0.5), paint);
    }
  }

  @override
  bool shouldRepaint(_RulingPainter oldDelegate) => false;
}

/// 二级项便签：展开时从卡里滑出一张浅黄纸。
class CardSlip extends StatelessWidget {
  const CardSlip({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 14, right: 12, top: 2, bottom: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
        decoration: BoxDecoration(
          color: CardBox.slip,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: CardBox.cardEdge, width: 0.7),
          boxShadow: const [
            BoxShadow(
              color: CardBox.shadowSoft,
              offset: Offset(0, 2),
              blurRadius: 5,
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

/// 卡面铜扣开关：没扣上是一圈暗铜空心环，扣上后成一颗凸起的亮铜钮。
class BrassSnap extends StatelessWidget {
  const BrassSnap({
    super.key,
    required this.value,
    this.onChanged,
    this.size = 30,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final double size;

  /// 钮面颜色（关 → 开），供测试取色。
  static Color snapColor(bool on) =>
      Color.lerp(_BrassSnapPainter.brassOff, _BrassSnapPainter.brass, on ? 1 : 0)!;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      toggled: value,
      label: value ? 'on' : 'off',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.40,
          child: SizedBox(
            width: size,
            height: size,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: value ? 1 : 0, end: value ? 1 : 0),
              duration: still ? Duration.zero : const Duration(milliseconds: 220),
              // easeOutBack 带一点过冲：扣上时钮会略微弹一下。
              curve: Curves.easeOutBack,
              builder: (context, t, _) => CustomPaint(
                painter: _BrassSnapPainter(progress: t),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrassSnapPainter extends CustomPainter {
  const _BrassSnapPainter({required this.progress});

  /// 0＝没扣上（空心环） 1＝扣上（凸起亮钮）；允许略超 1 作为回弹。
  final double progress;

  static const brass = CardBox.brass;
  static const brassOff = CardBox.brassOff;

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.width;
    final c = Offset(d / 2, d / 2);
    final on = progress.clamp(0.0, 1.0);
    final over = progress > 1 ? progress - 1 : 0.0;
    final r = d / 2 - 2.2;

    // 卡面上的压痕凹槽：铜件嵌在卡上。
    canvas.drawCircle(
      c,
      r + 1.3,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x4d4d3c2c),
    );
    canvas.drawCircle(c, r + 0.6, Paint()..color = const Color(0x1f4d3c2c));

    // 铜钮：没扣上是平头的旧铜，扣上后变亮金并凸起来（投影更实、高光更强）。
    final base = Color.lerp(brassOff, brass, on)!;
    final rr = (r - 1.0) * (0.84 + 0.16 * on) * (1 + over * 0.5);
    canvas.drawCircle(
      c + Offset(0.4, 0.7 + 1.5 * on),
      rr,
      Paint()..color = const Color(0xff2a1c10).withValues(alpha: 0.20 + 0.26 * on),
    );
    canvas.drawCircle(
      c,
      rr,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.45),
          radius: 0.95,
          colors: [
            Color.lerp(base, const Color(0xfffff3d6), 0.22 + 0.36 * on)!,
            base,
            Color.lerp(base, const Color(0xff3a2410), 0.42)!,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: rr)),
    );
    canvas.drawCircle(
      c,
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0x99401f08),
    );

    // 一字槽：螺丝口，扣上时跟着转一个角度。
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(progress * 1.2 - 0.3);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: rr * 1.25, height: rr * 0.30),
        Radius.circular(rr * 0.15),
      ),
      Paint()..color = const Color(0x8c342112),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset(0, rr * 0.08), width: rr * 1.25, height: rr * 0.13),
        Radius.circular(rr * 0.07),
      ),
      Paint()..color = const Color(0x38ffe8c0),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BrassSnapPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
