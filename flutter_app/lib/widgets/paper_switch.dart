import 'package:flutter/material.dart';

/// 纸面拨杆开关：一条深胡桃木条，上面一颗黄铜圆钮在左（关）或右（开）。
/// 替代设置页里的系统胶囊开关——那套白底滑块跟房间的木头、黄铜、旧纸不搭。
class PaperSwitch extends StatelessWidget {
  const PaperSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.width = 54,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final double width;

  /// 钮面颜色（关 → 开），供测试取色。
  static Color stickColor(bool on) =>
      Color.lerp(_PaperSwitchPainter.brassOff, _PaperSwitchPainter.brass, on ? 1 : 0)!;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final still = MediaQuery.disableAnimationsOf(context);
    final height = width * 0.52;
    return Semantics(
      button: true,
      toggled: value,
      label: value ? 'on' : 'off',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.42,
          child: SizedBox(
            width: width,
            height: height,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: value ? 1 : 0, end: value ? 1 : 0),
              duration: still ? Duration.zero : const Duration(milliseconds: 190),
              curve: Curves.easeOutCubic,
              builder: (context, t, _) => CustomPaint(
                painter: _PaperSwitchPainter(progress: t),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaperSwitchPainter extends CustomPainter {
  const _PaperSwitchPainter({required this.progress});

  /// 0＝关（钮在左） 1＝开（钮在右）。
  final double progress;

  static const woodTop = Color(0xff7d5836);
  static const woodMid = Color(0xff5b3e23);
  static const woodLow = Color(0xff432b16);
  static const brass = Color(0xffc9974b);
  static const brassOff = Color(0xff95846e);

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final track = Rect.fromLTWH(0, 0, size.width, h);
    final rr = RRect.fromRectAndRadius(track, Radius.circular(h / 2));

    // 木条：上亮下暗的木纹渐变 + 底沿一道暗边，像一截嵌在纸上的木块。
    canvas.drawRRect(
      rr,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [woodTop, woodMid, woodLow],
          stops: [0.0, 0.5, 1.0],
        ).createShader(track),
    );
    // 底沿暗边（下缘一道细影，压出厚度）
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(0, h * 0.62, size.width, h * 0.38), Radius.circular(h / 2)),
      Paint()..color = const Color(0x33000000),
    );
    // 顶面高光
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(h * 0.22, h * 0.10, size.width - h * 0.44, h * 0.16),
          Radius.circular(h * 0.08)),
      Paint()..color = const Color(0x2affd9a8),
    );
    canvas.drawRRect(
      rr.deflate(0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x66000000),
    );

    // 黄铜圆钮：左右两端之间滑动，越到右越亮。
    final knobR = h * 0.36;
    final cx = h * 0.50 + (size.width - h) * progress;
    final knobCenter = Offset(cx, h * 0.50);
    final knobColor = Color.lerp(brassOff, brass, progress)!;
    final knobRect = Rect.fromCircle(center: knobCenter, radius: knobR);

    // 钮影
    canvas.drawCircle(
      knobCenter + Offset(0.5, 1.6),
      knobR,
      Paint()..color = const Color(0x66000000),
    );
    // 钮面
    canvas.drawCircle(
      knobCenter,
      knobR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.45),
          radius: 0.9,
          colors: [
            Color.lerp(knobColor, const Color(0xfffff2d2), 0.5)!,
            knobColor,
            Color.lerp(knobColor, const Color(0xff2c1c0d), 0.40)!,
          ],
          stops: const [0.0, 0.58, 1.0],
        ).createShader(knobRect),
    );
    canvas.drawCircle(
      knobCenter,
      knobR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0x99401f08),
    );

    // 一字槽：螺丝口的横线，随手拨过会转个角度。
    canvas.save();
    canvas.translate(cx, h * 0.50);
    canvas.rotate(progress * 1.1 - 0.2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset.zero, width: knobR * 1.7, height: knobR * 0.42),
        Radius.circular(knobR * 0.21),
      ),
      Paint()..color = const Color(0x88342112),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset(0, knobR * 0.10),
            width: knobR * 1.7,
            height: knobR * 0.18),
        Radius.circular(knobR * 0.09),
      ),
      Paint()..color = const Color(0x33ffe8c0),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PaperSwitchPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
