import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../../models/user_content.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../widgets/message_bubble.dart' show TornPaperPainter, tornRectPath;
import '../../widgets/photo_stack.dart';

/// 手账里撕下来的一页纸（2026-12-09）：床头那本手账的左页「日记」、右页「备忘录」
/// 点开后各揭下来一张——手撕边、铅笔横线格、墨色字。
/// 保存不用按钮也不用火漆章（用户 2026-12-09 判火漆「一眼 AI 味」）：右下角是
/// 「签名：」，点一下笔尖把名字写出来，写完才落款保存。不设「取消」，点纸外空白
/// 把纸推回去；键盘弹起时纸从下面收短，签名一直在。
class JournalPaperSheet extends StatelessWidget {
  const JournalPaperSheet({super.key, required this.child, this.seed = 91});

  final Widget child;
  final int seed;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: Transform.rotate(
        angle: -0.012,
        // 房间卡片里这张纸直接挂在半透明浮层下，没有 Scaffold，
        // 所以墨水与输入框需要的 Material 由纸自己带（透明的，不盖住纸色）。
        child: Material(
          type: MaterialType.transparency,
          child: Stack(children: [
            Positioned.fill(child: CustomPaint(painter: _SheetShadow(seed: seed))),
            Positioned.fill(
              child: CustomPaint(
                painter: TornPaperPainter(seed: seed, tint: PhotoBox.photoBack),
              ),
            ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 18, 14),
                child: child,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// 纸落在房间里的投影：与手撕边同一条路径，模糊一圈。
class _SheetShadow extends CustomPainter {
  const _SheetShadow({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      tornRectPath(size, seed).shift(const Offset(0, 7)),
      Paint()
        ..color = const Color(0x592a1c10)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
  }

  @override
  bool shouldRepaint(_SheetShadow old) => old.seed != seed;
}

/// 铅笔横线格：格子按可用高度画满，字直接落在格子上，没有输入框轮廓。
class RuledPaperField extends StatelessWidget {
  const RuledPaperField({
    super.key,
    required this.controller,
    this.hintText,
    this.lineHeight = 24,
  });

  final TextEditingController controller;
  final String? hintText;
  final double lineHeight;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, bounds) {
          final lines = (bounds.maxHeight / lineHeight).floor().clamp(2, 40);
          return Stack(children: [
            Positioned.fill(
              child: CustomPaint(painter: _Rules(lines: lines, line: lineHeight)),
            ),
            Positioned.fill(
              child: TextField(
                controller: controller,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(
                  fontSize: 15,
                  height: lineHeight / 15,
                  color: PhotoBox.ink,
                ),
                cursorColor: PhotoBox.pencil,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  hintText: hintText,
                  hintStyle: TextStyle(
                    fontSize: 14,
                    height: lineHeight / 14,
                    color: PhotoBox.inkFaint,
                  ),
                ),
              ),
            ),
          ]);
        },
      );
}

class _Rules extends CustomPainter {
  const _Rules({required this.lines, required this.line});

  final int lines;
  final double line;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = PhotoBox.ruling
      ..strokeWidth = 0.8;
    for (var i = 1; i <= lines; i++) {
      final y = i * line - 0.4;
      if (y > size.height) break;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_Rules old) => old.lines != lines || old.line != line;
}

/// 右下角的「签名：」——点一下，笔尖把名字一个字一个字写出来，
/// 写完才落款（[onSigned]）。签过一次就不再响应；保存失败时父级换 key 重签。
class SignatureLine extends StatefulWidget {
  const SignatureLine({
    super.key,
    required this.name,
    required this.onSigned,
    this.enabled = true,
  });

  final String name;
  final VoidCallback onSigned;
  final bool enabled;

  @override
  State<SignatureLine> createState() => _SignatureLineState();
}

class _SignatureLineState extends State<SignatureLine>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pen;
  late _SignatureLayout _layout;
  bool _fired = false;

  @override
  void initState() {
    super.initState();
    _layout = _SignatureLayout(widget.name);
    _pen = AnimationController(vsync: this, duration: _duration)
      ..addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(SignatureLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) {
      _layout.dispose();
      _layout = _SignatureLayout(widget.name);
    }
  }

  /// 一个字约 150ms，写完再带一笔落款。
  Duration get _duration =>
      Duration(milliseconds: (widget.name.runes.length * 150).clamp(600, 1500) + 360);

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_fired) {
      _fired = true;
      widget.onSigned();
    }
  }

  @override
  void dispose() {
    _pen.dispose();
    _layout.dispose();
    super.dispose();
  }

  void _start() {
    if (_fired || _pen.isAnimating || !widget.enabled) return;
    final still = MediaQuery.disableAnimationsOf(context) ||
        (Provider.of<SettingsProvider?>(context, listen: false)?.reduceMotion ??
            false);
    if (still) {
      // 减少动效：不播动画，名字直接落上去。
      _fired = true;
      _pen.value = 1;
      widget.onSigned();
      return;
    }
    _pen.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Semantics(
      button: true,
      label: l10n.signatureLabel,
      child: InkWell(
        onTap: widget.enabled ? _start : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 2, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  l10n.signatureLabel,
                  style: const TextStyle(
                    fontSize: 12.5,
                    letterSpacing: 0.4,
                    color: PhotoBox.pencil,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              AnimatedBuilder(
                animation: _pen,
                builder: (context, _) => CustomPaint(
                  size: const Size(108, 40),
                  painter: _SignaturePainter(
                    layout: _layout,
                    progress: _pen.value,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SignatureLayout {
  _SignatureLayout(String name)
      : runes = name.runes.toList(),
        full = TextPainter(
          text: TextSpan(text: name, style: _SignaturePainter._style),
          textDirection: TextDirection.ltr,
        )..layout() {
    final prefixWidths = <double>[];
    final glyphs = <TextPainter>[];
    for (var i = 0; i < runes.length; i++) {
      final prefix = TextPainter(
        text: TextSpan(
          text: String.fromCharCodes(runes.take(i)),
          style: _SignaturePainter._style,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      prefixWidths.add(prefix.width);
      prefix.dispose();
      glyphs.add(
        TextPainter(
          text: TextSpan(
            text: String.fromCharCodes([runes[i]]),
            style: _SignaturePainter._style,
          ),
          textDirection: TextDirection.ltr,
        )..layout(),
      );
    }
    this.prefixWidths = prefixWidths;
    this.glyphs = glyphs;
  }

  final List<int> runes;
  final TextPainter full;
  late final List<double> prefixWidths;
  late final List<TextPainter> glyphs;

  void dispose() {
    full.dispose();
    for (final glyph in glyphs) {
      glyph.dispose();
    }
  }
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter({required this.layout, required this.progress});

  final _SignatureLayout layout;
  final double progress;

  /// 前 76% 用来写字，剩下的画落款那一笔。
  static const _textPortion = 0.76;

  static const _style = TextStyle(
    fontFamily: 'Georgia',
    fontFamilyFallback: ['serif'],
    fontStyle: FontStyle.italic,
    fontSize: 20,
    height: 1.1,
    color: PhotoBox.ink,
  );

  @override
  bool shouldRepaint(_SignaturePainter old) =>
      old.progress != progress || old.layout != layout;

  @override
  void paint(Canvas canvas, Size size) {
    final base = size.height - 10;
    final dash = Paint()
      ..color = PhotoBox.inkFaint
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.round;
    for (var x = 0.0; x < size.width - 1; x += 6) {
      canvas.drawLine(
          Offset(x, base), Offset(math.min(x + 3.4, size.width), base), dash);
    }
    if (progress <= 0 || layout.runes.isEmpty) return;

    final textT = (progress / _textPortion).clamp(0.0, 1.0);
    final flourish =
        ((progress - _textPortion) / (1 - _textPortion)).clamp(0.0, 1.0);

    final runes = layout.runes;
    final full = layout.full;
    final scale = full.width > size.width ? size.width / full.width : 1.0;

    canvas.save();
    // 名字坐在签名线上：按基线大致落位（行高的 0.8 处是基线），不是按行高底边。
    canvas.translate(0, base - full.height * scale * 0.8 - 1);
    canvas.scale(scale, scale);
    final reveal = textT * runes.length;
    for (var i = 0; i < runes.length; i++) {
      final alpha = (reveal - i).clamp(0.0, 1.0);
      if (alpha <= 0) break;
      final glyph = layout.glyphs[i];
      // 手写的小起伏：每个字比基线略高略低，不是排好的印刷字。
      final wobble = math.sin(i * 1.9 + 0.6) * 1.1;
      canvas.saveLayer(
        Rect.fromLTWH(
          layout.prefixWidths[i],
          wobble,
          glyph.width,
          glyph.height,
        ),
        Paint()..color = const Color(0xffffffff).withValues(alpha: alpha),
      );
      glyph.paint(canvas, Offset(layout.prefixWidths[i], wobble));
      canvas.restore();
    }
    if (textT > 0 && textT < 1) {
      // 笔尖：跟着写到哪儿走到哪儿。
      canvas.drawCircle(
        Offset(full.width * textT, full.height * 0.62 + math.sin(textT * 9) * 1.4),
        1.7,
        Paint()..color = PhotoBox.ink,
      );
    }
    canvas.restore();

    if (flourish > 0) {
      // 落款那一笔跟着名字走，不比名字长太多。
      final endX = math.min(size.width - 4, full.width * scale + 10);
      final path = Path()
        ..moveTo(2, base + 3)
        ..quadraticBezierTo(endX * 0.45, base + 8, endX, base - 0.5);
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, metric.length * flourish),
        Paint()
          ..color = PhotoBox.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..strokeCap = StrokeCap.round,
      );
    }
  }
}

/// 纸墨月历（2026-12-10，用户：「月历也做成纸墨的样子」）：铅笔画的格子、墨色数字，
/// 不用系统日历那套圆角胶囊与蓝色。今天手画一圈朱砂，选中的那天盖一枚墨点，
/// 写过日记的日子底下一点朱砂；翻月是两道铅笔折线，不是图标按钮。
class PaperCalendar extends StatefulWidget {
  const PaperCalendar({
    super.key,
    required this.initialDate,
    required this.fetchDates,
    required this.onDateTap,
  });

  /// 打开时落在哪一天（也是初始选中的那天）。
  final DateTime initialDate;

  /// 某个月里写过日记的日期（`YYYY-MM-DD`）。
  final Future<List<String>> Function(String month) fetchDates;

  final void Function(DateTime date) onDateTap;

  @override
  State<PaperCalendar> createState() => _PaperCalendarState();
}

class _PaperCalendarState extends State<PaperCalendar> {
  static const _hPad = 4.0;

  late DateTime _month;
  late String _selected;
  Set<String> _marked = const {};

  @override
  void initState() {
    super.initState();
    _month = DateTime(widget.initialDate.year, widget.initialDate.month);
    _selected = _isoDate(widget.initialDate);
    _load();
  }

  String get _monthKey =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    final month = _monthKey;
    try {
      final dates = await widget.fetchDates(month);
      if (mounted && month == _monthKey) {
        setState(() => _marked = dates.toSet());
      }
    } catch (_) {
      if (mounted && month == _monthKey) setState(() => _marked = const {});
    }
  }

  void _shiftMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
    _load();
  }

  void _pick(DateTime date) {
    final iso = _isoDate(date);
    if (iso == _selected) return;
    setState(() => _selected = iso);
    widget.onDateTap(date);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final leading = DateTime(_month.year, _month.month, 1).weekday - 1; // 周一起头
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final rows = ((leading + days) / 7).ceil();
    final today = DateTime.now();

    return Column(children: [
      SizedBox(
        height: 26,
        child: Row(children: [
          _MonthArrow(
            label: l10n.calendarPrevMonth,
            flip: false,
            onTap: () => _shiftMonth(-1),
          ),
          Expanded(
            child: Text(
              l10n.calendarTitle(_month.year, _month.month),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'Georgia',
                fontFamilyFallback: ['serif'],
                fontSize: 14.5,
                letterSpacing: 1.2,
                color: PhotoBox.ink,
              ),
            ),
          ),
          _MonthArrow(
            label: l10n.calendarNextMonth,
            flip: true,
            onTap: () => _shiftMonth(1),
          ),
        ]),
      ),
      const SizedBox(height: 2),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: _hPad),
        child: Row(children: [
          for (final d in [
            l10n.weekday1,
            l10n.weekday2,
            l10n.weekday3,
            l10n.weekday4,
            l10n.weekday5,
            l10n.weekday6,
            l10n.weekday7,
          ])
            Expanded(
              child: Center(
                child: Text(
                  d,
                  style: const TextStyle(
                    fontSize: 10.5,
                    letterSpacing: 0.5,
                    color: PhotoBox.pencil,
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 3),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _hPad),
          child: LayoutBuilder(builder: (context, bounds) {
            final cell = math.min(bounds.maxWidth / 7, bounds.maxHeight / rows);
            final fontSize = (cell * 0.52).clamp(9.0, 13.0);
            return Stack(children: [
              Positioned.fill(
                child: CustomPaint(painter: _CalendarGrid(rows: rows)),
              ),
              Column(children: [
                for (var r = 0; r < rows; r++)
                  Expanded(
                    child: Row(children: [
                      for (var c = 0; c < 7; c++)
                        Expanded(
                          child: _dayCell(
                            r * 7 + c - leading + 1,
                            days,
                            fontSize,
                            cell,
                            today,
                          ),
                        ),
                    ]),
                  ),
              ]),
            ]);
          }),
        ),
      ),
    ]);
  }

  Widget _dayCell(int d, int days, double fontSize, double cell, DateTime today) {
    if (d < 1 || d > days) return const SizedBox.shrink();
    final date = DateTime(_month.year, _month.month, d);
    final iso = _isoDate(date);
    final isToday = today.year == date.year &&
        today.month == date.month &&
        today.day == date.day;
    final isSelected = iso == _selected;
    final hasDiary = _marked.contains(iso);
    return Semantics(
      button: true,
      selected: isSelected,
      label: iso,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _pick(date),
        child: Center(
          child: SizedBox(
            width: cell,
            height: cell,
            child: Stack(alignment: Alignment.center, children: [
              if (isSelected)
                Positioned.fill(child: CustomPaint(painter: _InkBlob(seed: d)))
              else if (isToday)
                Positioned.fill(child: CustomPaint(painter: _InkRing(seed: d))),
              // 数字和底下那点朱砂（写过日记）贴在一起，不甩到格子底边。
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(
                    '$d',
                    style: TextStyle(
                      fontFamily: 'Georgia',
                      fontFamilyFallback: const ['serif'],
                      fontSize: fontSize,
                      height: 1.0,
                      fontWeight: (isToday || isSelected)
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: isSelected
                          ? PhotoBox.photoBack
                          : PhotoBox.ink.withValues(alpha: isToday ? 0.95 : 0.78),
                    ),
                  ),
                  if (hasDiary)
                    Container(
                      margin: const EdgeInsets.only(top: 2),
                      width: 3.2,
                      height: 3.2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected ? PhotoBox.photoBack : PhotoBox.seal,
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 翻月的两道铅笔折线（不是图标按钮）。
class _MonthArrow extends StatelessWidget {
  const _MonthArrow({
    required this.label,
    required this.flip,
    required this.onTap,
  });

  final String label;
  final bool flip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 26,
            child: CustomPaint(painter: _ChevronPainter(flip: flip)),
          ),
        ),
      );
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter({required this.flip});

  final bool flip;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final dir = flip ? 1.0 : -1.0;
    final path = Path()
      ..moveTo(cx - 3.2 * dir, cy - 5)
      ..lineTo(cx + 2.6 * dir, cy)
      ..lineTo(cx - 3.2 * dir, cy + 5);
    canvas.drawPath(
      path,
      Paint()
        ..color = PhotoBox.pencil
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ChevronPainter old) => old.flip != flip;
}

/// 月历的铅笔格：横竖都画满，月初月末的空格子也在，像一张真表格。
class _CalendarGrid extends CustomPainter {
  const _CalendarGrid({required this.rows});

  final int rows;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = PhotoBox.ruling
      ..strokeWidth = 0.8;
    final rowH = size.height / rows;
    final colW = size.width / 7;
    for (var r = 0; r <= rows; r++) {
      final y = (r * rowH).clamp(0.0, size.height);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    for (var c = 0; c <= 7; c++) {
      final x = (c * colW).clamp(0.0, size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_CalendarGrid old) => old.rows != rows;
}

/// 今天：手画的一圈朱砂，起笔偏一点、收笔略过头，不是几何正圆。
class _InkRing extends CustomPainter {
  const _InkRing({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 1.4;
    final start = -math.pi / 2 + (seed % 5) * 0.25;
    final path = Path();
    const steps = 28;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final a = start + t * (math.pi * 2 + 0.28);
      final wob = math.sin(t * math.pi * 3 + seed) * 0.55;
      final p = c +
          Offset(math.cos(a) * (r + wob), math.sin(a) * (r + wob) * 0.97);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = PhotoBox.seal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_InkRing old) => old.seed != seed;
}

/// 选中的那天：盖上去的一枚墨点，边缘略不齐、墨略洇开。
class _InkBlob extends CustomPainter {
  const _InkBlob({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 1.6;
    final path = Path();
    const steps = 24;
    for (var i = 0; i < steps; i++) {
      final a = (i / steps) * math.pi * 2;
      final wob = math.sin(a * 3 + seed * 0.7) * 0.5 + math.sin(a * 5 + seed) * 0.25;
      final p = c + Offset(math.cos(a) * (r + wob), math.sin(a) * (r + wob));
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = PhotoBox.ink.withValues(alpha: 0.9)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.4),
    );
  }

  @override
  bool shouldRepaint(_InkBlob old) => old.seed != seed;
}

String _isoDate(DateTime date) =>
    "${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";

DateTime? _parseDate(String? raw) {
  if (raw == null) return null;
  final parts = raw.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  return DateTime(year, month, day);
}

/// 签名用用户自己的名字；没登录信息时退到「我」。
String _signerName(BuildContext context) {
  final name =
      (Provider.of<SettingsProvider?>(context, listen: false)?.nickname ?? '')
          .trim();
  return name.isEmpty ? AppLocalizations.of(context)!.me : name;
}

/// 左页「日记」揭下来的那张纸：内容照记忆本「日记」页——顶部月历（有日记的日子
/// 带点），点一天就写那天；下面仍是手账的铅笔横线格，写完右下角签名落款。
class DiaryPaperSheet extends StatefulWidget {
  const DiaryPaperSheet({super.key, this.entry});

  final UserDiaryEntry? entry;

  @override
  State<DiaryPaperSheet> createState() => _DiaryPaperSheetState();
}

class _DiaryPaperSheetState extends State<DiaryPaperSheet> {
  late DateTime _date;
  late final TextEditingController _contentCtrl;
  List<UserDiaryEntry> _diaries = const [];
  bool _loading = true;
  bool _saving = false;
  String? _notice;
  int _signEpoch = 0;
  final Map<String, String> _drafts = {};

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _date = _parseDate(widget.entry?.diaryDate) ??
        DateTime(now.year, now.month, now.day);
    _contentCtrl = TextEditingController(text: widget.entry?.content ?? "");
    _load();
  }

  @override
  void dispose() {
    _contentCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await ApiClient().getDiaries();
      if (!mounted) return;
      setState(() {
        _diaries = list;
        _loading = false;
        final iso = _isoDate(_date);
        final hit = list.where((e) => e.diaryDate == iso).firstOrNull;
        if (hit != null && !_drafts.containsKey(iso)) {
          _contentCtrl.text = hit.content;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _selectDay(DateTime day) {
    final next = _isoDate(day);
    final current = _isoDate(_date);
    if (next == current) return;
    _drafts[current] = _contentCtrl.text;
    final hit = _diaries.where((e) => e.diaryDate == next).firstOrNull;
    setState(() {
      _date = day;
      _notice = null;
      _contentCtrl.text = _drafts[next] ?? hit?.content ?? "";
    });
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) {
      // 没写内容：纸脚出一行朱砂小字，签名退回去等重签。
      setState(() {
        _notice = l10n.contentRequired;
        _signEpoch++;
      });
      return;
    }
    setState(() {
      _notice = null;
      _saving = true;
    });
    try {
      await ApiClient().upsertDiary(_isoDate(_date), content);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _notice = l10n.saveFailedErr(e.toString());
        _signEpoch++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return JournalPaperSheet(
      seed: 91,
      child: LayoutBuilder(builder: (context, bounds) {
        final calendarHeight = (bounds.maxHeight * 0.40).clamp(160.0, 235.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: calendarHeight,
              child: _loading
                  ? const SizedBox.shrink()
                  : PaperCalendar(
                      initialDate: _date,
                      fetchDates: (month) async => [
                        for (final e in _diaries)
                          if (e.diaryDate.startsWith('$month-')) e.diaryDate,
                      ],
                      onDateTap: _selectDay,
                    ),
            ),
            const SizedBox(height: 4),
            const _PencilRule(),
            const SizedBox(height: 6),
            Row(children: [
              Text(
                l10n.diary,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                  color: PhotoBox.ink,
                ),
              ),
              const Spacer(),
              Text(
                _isoDate(_date),
                style: const TextStyle(
                  fontSize: 12.5,
                  letterSpacing: 0.4,
                  color: PhotoBox.pencil,
                ),
              ),
            ]),
            const SizedBox(height: 4),
            Expanded(child: RuledPaperField(controller: _contentCtrl)),
            const SizedBox(height: 6),
            if (_notice != null) PaperNotice(text: _notice!),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: PencilNote(
                    text: l10n.diaryAiReadsHint,
                    align: TextAlign.left,
                  ),
                ),
                const SizedBox(width: 6),
                SignatureLine(
                  key: ValueKey(_signEpoch),
                  name: _signerName(context),
                  enabled: !_saving,
                  onSigned: _save,
                ),
              ],
            ),
          ],
        );
      }),
    );
  }
}

/// 右页「备忘录」揭下来的那张纸：标题占一行格，下面写正文，右下角签名落款。
class MemoPaperSheet extends StatefulWidget {
  const MemoPaperSheet({super.key, this.memo});

  final UserMemo? memo;

  @override
  State<MemoPaperSheet> createState() => _MemoPaperSheetState();
}

class _MemoPaperSheetState extends State<MemoPaperSheet> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  bool _saving = false;
  String? _notice;
  int _signEpoch = 0;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.memo?.title ?? "");
    _contentCtrl = TextEditingController(text: widget.memo?.content ?? "");
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final title = _titleCtrl.text.trim();
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) {
      setState(() {
        _notice = l10n.contentRequired;
        _signEpoch++;
      });
      return;
    }
    setState(() {
      _notice = null;
      _saving = true;
    });
    try {
      final api = ApiClient();
      final memo = widget.memo;
      if (memo == null) {
        await api.createMemo(title: title, content: content);
      } else {
        await api.updateMemo(memo.id, title: title, content: content);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _notice = l10n.saveFailedErr(e.toString());
        _signEpoch++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return JournalPaperSheet(
      seed: 57,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.memoTitle,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
              color: PhotoBox.ink,
            ),
          ),
          const SizedBox(height: 4),
          TextField(
            controller: _titleCtrl,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: PhotoBox.ink,
            ),
            cursorColor: PhotoBox.pencil,
            decoration: InputDecoration(
              border: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              hintText: l10n.memoTitleHint,
              hintStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: PhotoBox.inkFaint,
              ),
            ),
          ),
          const SizedBox(height: 2),
          const _PencilRule(),
          const SizedBox(height: 8),
          Expanded(child: RuledPaperField(controller: _contentCtrl)),
          const SizedBox(height: 6),
          if (_notice != null) PaperNotice(text: _notice!),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: PencilNote(
                  text: l10n.journalSignHint,
                  align: TextAlign.left,
                ),
              ),
              const SizedBox(width: 6),
              SignatureLine(
                key: ValueKey(_signEpoch),
                name: _signerName(context),
                enabled: !_saving,
                onSigned: _save,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 没写内容／没存上时，纸页脚上多出的一行朱砂小字（不弹系统提示条）。
class PaperNotice extends StatelessWidget {
  const PaperNotice({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 12,
            height: 1.4,
            color: PhotoBox.seal,
          ),
        ),
      );
}

/// 标题下面那一道铅笔线：标题写在这条线上。
class _PencilRule extends StatelessWidget {
  const _PencilRule();

  @override
  Widget build(BuildContext context) => const SizedBox(
        height: 1,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(color: PhotoBox.ruling),
        ),
      );
}
