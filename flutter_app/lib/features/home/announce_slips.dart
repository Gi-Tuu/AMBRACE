import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../../services/api_client.dart';
import '../../widgets/photo_stack.dart';

/// 喇叭喷出来的更新纸条：一条一次更新，原尺寸从喇叭口滑出来，再按重力掉在下方。
///
/// 点喇叭再喷一条更早的（由场景上报 `announce:more`，走 [more] 计数）；
/// 点一张纸条，它飞到屏幕中间展开成一张纸，写该次更新的内容与原因。
/// 纸条本身是纸墨语言：旧纸底、手撕边；不描边，靠投影分出前后。
/// 落点不排版：纸落在哪、压在谁身上、歪成什么角度，都由物理决定。
class AnnounceSlips extends StatefulWidget {
  const AnnounceSlips({
    super.key,
    required this.mouth,
    required this.dir,
    required this.screen,
    required this.closing,
    required this.onGone,
    required this.onDetail,
    required this.more,
    required this.outside,
  });

  /// 喇叭口在屏幕上的位置（场景上报，纯像素）。
  final Offset mouth;

  /// 喇叭口朝向（场景上报，屏幕空间单位向量，y 向下）。
  final Offset dir;

  /// 画布尺寸（场景上报）。
  final Size screen;

  /// 场景已收纸：纸条碎成一条条飘散消失，碎完调 [onGone]。
  final bool closing;

  final VoidCallback onGone;

  /// 详情开/关：让场景把虚化的房间再压暗一档。
  final ValueChanged<bool> onDetail;

  /// 场景点喇叭：每跳一次多喷一条更早的。
  final ValueNotifier<int> more;

  /// 场景点纸外/按返回：先收详情。
  final ValueNotifier<int> outside;

  @override
  State<AnnounceSlips> createState() => _AnnounceSlipsState();
}

/// 一张纸条的内容：一天更新，或一句占位（空态/失败）。
class _Row {
  _Row({this.day, this.text = '', this.retry = false});

  final Map<String, dynamic>? day;
  final String text;
  final bool retry;

  String label() {
    final d = day;
    if (d == null) return text;
    final date = d['date']?.toString() ?? '';
    final title = d['title']?.toString() ?? '';
    return title.isEmpty ? date : '$date · $title';
  }
}

/// 纸条的物理状态：位置是中心点，角度为弧度。
class _SlipBody {
  _SlipBody({
    required this.row,
    required this.pos,
    required this.vel,
    required this.throwVel,
    required this.angle,
    required this.angVel,
    required this.restAngle,
  });

  final int row;
  Offset pos;
  Offset vel;

  /// 整张滑出喇叭口之后的速度：比推出来那一下慢得多（纸很轻）。
  final Offset throwVel;

  double angle;
  double angVel;

  /// 落稳后慢慢摆到的角度：每张各不相同，叠在一起才显得凌乱。
  final double restAngle;

  /// 还在喇叭口里往外滑（没滑出来之前不翻跟头、不往下掉）。
  bool emerging = true;
  bool resting = false;
  double age = 0;
  int bounces = 0;
}

/// 托住一张纸的那一层：屏幕底，或下面某张已经落稳的纸。
class _Support {
  const _Support(this.y, this.slip);

  final double y;
  final _SlipBody? slip;
}

/// 收纸时纸条碎成的一条。
class _Piece {
  const _Piece({
    required this.rect,
    required this.delay,
    required this.drift,
    required this.spin,
    required this.fall,
  });

  /// 这一条在纸条自身坐标里的位置。
  final Rect rect;
  final double delay;
  final double drift;
  final double spin;
  final double fall;
}

class _AnnounceSlipsState extends State<AnnounceSlips>
    with TickerProviderStateMixin {
  late final AnimationController _out = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );
  late final AnimationController _detailC = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );
  late final Ticker _ticker = createTicker(_tick);
  final math.Random _rng = math.Random(11);

  List<Map<String, dynamic>> _days = [];
  bool _loading = true;
  String? _error;

  /// 每一行内容，以及已经喷出来的纸条。
  final List<_Row> _rows = [];
  final List<_SlipBody> _bodies = [];

  /// 收纸时每张纸条碎成的条：生成一次，之后每帧复用。
  final Map<int, List<_Piece>> _pieces = {};

  /// 已经喷出（含还在排队喷出）的条数。
  int _emitted = 0;

  /// 正在展示详情的那一条（按行索引），null＝没开。
  int? _detail;
  Rect _detailFrom = Rect.zero;

  Duration? _lastTick;

  @override
  void initState() {
    super.initState();
    widget.more.addListener(_spitOne);
    widget.outside.addListener(_closeDetail);
    _load();
  }

  @override
  void didUpdateWidget(AnnounceSlips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.more != widget.more) {
      oldWidget.more.removeListener(_spitOne);
      widget.more.addListener(_spitOne);
    }
    if (oldWidget.outside != widget.outside) {
      oldWidget.outside.removeListener(_closeDetail);
      widget.outside.addListener(_closeDetail);
    }
    if (widget.closing && !oldWidget.closing) {
      _ticker.stop();
      _out.forward().whenComplete(() {
        if (mounted) widget.onGone();
      });
    }
  }

  @override
  void dispose() {
    widget.more.removeListener(_spitOne);
    widget.outside.removeListener(_closeDetail);
    _ticker.dispose();
    _out.dispose();
    _detailC.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ApiClient().dio.get('/api/v1/system/updates');
      final days = (r.data as Map<String, dynamic>)['days'] as List? ?? [];
      if (!mounted) return;
      setState(() {
        _days = days.cast<Map<String, dynamic>>();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = AppLocalizations.of(context)!.loadFailedCheckServer;
        _loading = false;
      });
    }
    if (!mounted) return;
    _fillRows();
  }

  /// 把数据（或占位文案）排成行，并先喷出前几条。
  void _fillRows() {
    final l10n = AppLocalizations.of(context)!;
    _rows
      ..clear()
      ..addAll(
        _days.isEmpty
            ? [_Row(text: l10n.announceTapeQuiet)]
            : _error != null
            ? [_Row(text: _error!, retry: true)]
            : _days.map((d) => _Row(day: d)),
      );
    _bodies.clear();
    _pieces.clear();
    _emitted = 0;
    final first = math.min(3, _rows.length);
    for (var i = 0; i < first; i++) {
      _spit(delayMs: i * 140);
    }
  }

  /// 喇叭再喷一条更早的；喷完了就不动。
  void _spitOne() {
    if (_loading || _emitted >= _rows.length) return;
    _spit();
  }

  void _spit({int delayMs = 0}) {
    if (_emitted >= _rows.length) return;
    final row = _emitted++;
    if (delayMs <= 0) {
      _launch(row);
      return;
    }
    Future<void>.delayed(Duration(milliseconds: delayMs), () {
      if (mounted) _launch(row);
    });
  }

  void _launch(int row) {
    setState(() => _bodies.add(_makeBody(row)));
    _lastTick = null;
    if (!_ticker.isActive) _ticker.start();
  }

  // ---- 尺寸与物理 ----
  static const double _slipH = 48;
  static const double _gravity = 2400;
  static const double _terminal = 980;

  double get _slipW {
    final room = widget.screen.width - widget.mouth.dx - 14;
    return room.clamp(160.0, 240.0);
  }

  /// 屏幕底（平放时的中心高度）。
  double get _floorY => widget.screen.height - 14 - _slipH / 2;

  /// 这张纸落稳时的中心高度：按它自己的落稳角度算，歪着的那个角才不会掉出屏幕。
  double _floorFor(_SlipBody b) =>
      widget.screen.height -
      14 -
      (_slipW / 2 * math.sin(b.restAngle).abs() +
          _slipH / 2 * math.cos(b.restAngle).abs());

  /// 喇叭口朝向（屏幕空间，y 向下）。
  double get _dirAngle => math.atan2(widget.dir.dy, widget.dir.dx);

  /// 纸条沿喇叭口方向的一半长度（按当前角度算）。
  double _extentAlong(double angle) {
    final a = angle - _dirAngle;
    return _slipW / 2 * math.cos(a).abs() + _slipH / 2 * math.sin(a).abs();
  }

  _SlipBody _makeBody(int row) {
    final dir = widget.dir;
    final angle = _dirAngle;
    // 起点整张藏在喇叭里（喇叭口那个半平面的后面），再原尺寸滑出来——
    // 不是从一个小点放大。
    final start = widget.mouth - dir * (_slipW / 2 + 4);
    // 滑出喇叭口之后慢下来，方向带一点随机，纸才飘得散。
    final spread = (_rng.nextDouble() - 0.5) * 0.26;
    final throwVel =
        Offset(math.cos(angle + spread), math.sin(angle + spread)) *
        (150 + _rng.nextDouble() * 270);
    return _SlipBody(
      row: row,
      pos: start,
      vel: dir * 880,
      throwVel: throwVel,
      angle: angle,
      angVel: (_rng.nextDouble() - 0.5) * 5,
      restAngle: (_rng.nextDouble() - 0.5) * 0.9,
    );
  }

  /// 这张纸此刻会被哪一层托住：屏幕底，或横向重叠够多的、已经落稳的某张纸。
  _Support _supportFor(_SlipBody b) {
    var y = _floorFor(b);
    _SlipBody? slip;
    for (final o in _bodies) {
      if (identical(o, b) || !o.resting) continue;
      if ((b.pos.dx - o.pos.dx).abs() > _slipW * 0.78) continue;
      final top = o.pos.dy - _slipH * 0.55;
      // 已经掉到它下面去了就不算（不从下面把它顶上来）。
      if (top > b.pos.dy + 0.5) continue;
      if (top > y) {
        y = top;
        slip = o;
      }
    }
    return _Support(y, slip);
  }

  void _tick(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    if (last == null) return;
    final dt = math.min(0.033, (elapsed - last).inMicroseconds / 1e6);
    if (dt <= 0) return;
    var active = false;
    final half = _slipW / 2;
    for (final b in _bodies) {
      if (b.resting) continue;
      active = true;
      b.age += dt;
      if (b.emerging) {
        // 还在喇叭口里：沿喇叭口方向直着滑出去，尾巴离开喇叭口再交给重力。
        b.pos += b.vel * dt;
        if (b.pos.dx + half > widget.screen.width - 4) {
          // 屏幕太窄、还没滑出来就贴边了：直接算滑出来了。
          b.pos = Offset(widget.screen.width - 4 - half, b.pos.dy);
          b.emerging = false;
          b.vel = b.throwVel;
        }
        final rel = b.pos - widget.mouth;
        final along = rel.dx * widget.dir.dx + rel.dy * widget.dir.dy;
        if (along - _extentAlong(b.angle) >= 0) {
          b.emerging = false;
          b.vel = b.throwVel;
        }
        continue;
      }
      // 纸很轻：横向被空气拖慢，翻滚着往下掉，角度往自己的落稳角度摆。
      b.vel = Offset(
        b.vel.dx * math.pow(0.32, dt),
        math.min(b.vel.dy + _gravity * dt, _terminal),
      );
      b.pos += b.vel * dt;
      b.angVel += (b.restAngle - b.angle) * 16 * dt;
      b.angVel *= math.pow(0.22, dt);
      b.angle += b.angVel * dt;
      if (b.pos.dx + half > widget.screen.width - 4) {
        b.pos = Offset(widget.screen.width - 4 - half, b.pos.dy);
        b.vel = Offset(-b.vel.dx * 0.3, b.vel.dy);
      } else if (b.pos.dx - half < 4) {
        b.pos = Offset(4 + half, b.pos.dy);
        b.vel = Offset(-b.vel.dx * 0.3, b.vel.dy);
      }
      final support = _supportFor(b);
      if (b.pos.dy < support.y) continue;
      b.pos = Offset(b.pos.dx, support.y);
      if (b.vel.dy > 150 && b.bounces < 2) {
        // 落地弹一下，横向也吃掉一部分速度。
        b.vel = Offset(b.vel.dx * 0.55, -b.vel.dy * 0.24);
        b.angVel = b.angVel * 0.4 + (_rng.nextDouble() - 0.5) * 1.6;
        b.bounces++;
      } else {
        // 贴着这一层滑一小段，角度慢慢摆到自己的落稳角度（每张各不相同）。
        b.vel = Offset(b.vel.dx * math.pow(0.012, dt), 0);
        b.angVel *= math.pow(0.02, dt);
        b.angle += (b.restAngle - b.angle) * math.min(1, dt * 5);
        if (b.vel.dx.abs() < 5) {
          b.vel = Offset.zero;
          b.resting = true;
        }
      }
      final on = support.slip;
      if (on != null && !b.resting) {
        // 落在别的纸上：往旁边滑开一点，别整整齐齐叠成一摞。
        final away = b.pos.dx >= on.pos.dx ? 1.0 : -1.0;
        final push = 90 + (_floorY - support.y) * 1.4 + _rng.nextDouble() * 60;
        b.vel = Offset(b.vel.dx + away * push, b.vel.dy);
      }
    }
    if (!active) {
      _ticker.stop();
      _lastTick = null;
    }
    setState(() {});
  }

  void _openDetail(int row) {
    final body = _bodies.firstWhere((b) => b.row == row);
    if (_rows[row].day == null) {
      if (_rows[row].retry) _load();
      return;
    }
    if (_detail != null) {
      setState(() => _detail = row);
      return;
    }
    setState(() {
      _detail = row;
      _detailFrom = Rect.fromCenter(
        center: body.pos,
        width: _slipW,
        height: _slipH,
      );
    });
    _detailC.forward();
    widget.onDetail(true);
  }

  void _closeDetail() {
    if (_detail == null) return;
    widget.onDetail(false);
    _detailC.reverse().whenComplete(() {
      if (mounted) setState(() => _detail = null);
    });
  }

  Rect _sheetRect(AppLocalizations l10n, Map<String, dynamic> day) {
    final w = (widget.screen.width * 0.88).clamp(240.0, 420.0);
    final top = widget.screen.height * 0.12;
    final room = (widget.screen.height - top - 12).clamp(160.0, 520.0);
    final h = _sheetContentHeight(l10n, day, w - 40).clamp(160.0, room);
    return Rect.fromLTWH((widget.screen.width - w) / 2, top, w, h);
  }

  /// 详情纸按内容定高：内容短就不撑出一大片空白，太长则纸内滚动。
  double _sheetContentHeight(
    AppLocalizations l10n,
    Map<String, dynamic> day,
    double inner,
  ) {
    final items = (day['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final date = day['date']?.toString() ?? '';
    final title = day['title']?.toString() ?? '';
    // 上下留白 + 标题下的墨线与间距。
    double h = 18 + 26 + 8 + 2 + 10;
    h += _measure(
      title.isEmpty ? date : '$date · $title',
      const TextStyle(
        color: PhotoBox.ink,
        fontSize: 16,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.3,
      ),
      inner - 19,
    );
    if (items.isEmpty) {
      return h +
          _measure(
            l10n.updateNoDetail,
            const TextStyle(color: PhotoBox.pencil, fontSize: 13),
            inner,
          );
    }
    for (final item in items) {
      h += _measure(
        item['content']?.toString() ?? '',
        const TextStyle(color: PhotoBox.ink, fontSize: 14, height: 1.5),
        inner,
      );
      final reason = item['reason']?.toString() ?? '';
      if (reason.isNotEmpty) {
        h += 2 +
            _measure(
              l10n.updateReason(reason),
              const TextStyle(color: PhotoBox.pencil, fontSize: 12, height: 1.4),
              inner,
            );
      }
      h += 12;
    }
    return h;
  }

  double _measure(String text, TextStyle style, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
    )..layout(maxWidth: width);
    return painter.height;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Stack(children: [
      // 纸条：按喷出的先后叠放，后喷的压在先喷的上面。
      for (final body in _bodies) _slip(body),
      if (_detail != null)
        // 详情开着时，纸外的点击先收详情（真机上由这层接；Web 预览里由场景报 outside）。
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _closeDetail,
          ),
        ),
      if (_detail case final row?)
        AnimatedBuilder(
          animation: _detailC,
          builder: (context, child) {
            final t = Curves.easeOutCubic.transform(_detailC.value);
            final rect = Rect.lerp(
              _detailFrom,
              _sheetRect(l10n, _rows[row].day!),
              t,
            )!;
            return Positioned.fromRect(rect: rect, child: child!);
          },
          child: _sheet(l10n, _rows[row].day!),
        ),
    ]);
  }

  Widget _slip(_SlipBody body) {
    final row = _rows[body.row];
    final content = _slipContent(
      row,
      onTap: widget.closing || (row.day == null && !row.retry)
          ? null
          : () => _openDetail(body.row),
    );
    if (widget.closing) return _shredded(body, content);
    final rotated = Transform.rotate(angle: body.angle, child: content);
    return Positioned(
      left: body.pos.dx - _slipW / 2,
      top: body.pos.dy - _slipH / 2,
      width: _slipW,
      height: _slipH,
      child: body.emerging
          ? ClipPath(
              // 还在喇叭里：喇叭口那个半平面后面的部分不画，
              // 看起来就是原尺寸从喇叭口滑出来，而不是凭空冒出来。
              clipper: _MouthClipper(
                mouth: widget.mouth -
                    Offset(
                      body.pos.dx - _slipW / 2,
                      body.pos.dy - _slipH / 2,
                    ),
                dir: widget.dir,
              ),
              child: rotated,
            )
          : rotated,
    );
  }

  Widget _slipContent(_Row row, {required VoidCallback? onTap}) {
    return SizedBox(
      width: _slipW,
      height: _slipH,
      child: GestureDetector(
        onTap: onTap,
        child: CustomPaint(
          painter: const _SlipPainter(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  if (row.day != null) ...[
                    Container(width: 8, height: 8, color: PhotoBox.seal),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      row.label(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: row.day == null
                            ? PhotoBox.pencil
                            : PhotoBox.ink,
                        fontSize: 13,
                        fontWeight: row.day == null
                            ? FontWeight.w400
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 收纸：整张纸碎成几条，各自飘开、翻着往下掉、淡掉。
  Widget _shredded(_SlipBody body, Widget content) {
    final pieces = _pieces.putIfAbsent(body.row, _makePieces);
    final t = _out.value;
    return Stack(children: [for (final p in pieces) _piece(body, p, t, content)]);
  }

  List<_Piece> _makePieces() {
    const n = 5;
    final cuts = <double>[0];
    for (var i = 1; i < n; i++) {
      cuts.add(
        (_slipW * i / n + (_rng.nextDouble() - 0.5) * 14).clamp(
          8.0,
          _slipW - 8,
        ),
      );
    }
    cuts.add(_slipW);
    return [
      for (var i = 0; i < n; i++)
        _Piece(
          rect: Rect.fromLTRB(cuts[i], 0, cuts[i + 1], _slipH),
          delay: i * 0.05 + _rng.nextDouble() * 0.06,
          drift: (_rng.nextDouble() - 0.5) * 90,
          spin: (_rng.nextDouble() - 0.5) * 2.4,
          fall: 60 + _rng.nextDouble() * 130,
        ),
    ];
  }

  Widget _piece(_SlipBody body, _Piece p, double t, Widget content) {
    // 这一条在屏幕上的中心：纸条自己的位置与角度先算好，再加飘出去的位移。
    final local = p.rect.center - Offset(_slipW / 2, _slipH / 2);
    final c = math.cos(body.angle);
    final s = math.sin(body.angle);
    final world = body.pos +
        Offset(local.dx * c - local.dy * s, local.dx * s + local.dy * c);
    final k = ((t - p.delay) / (1 - p.delay)).clamp(0.0, 1.0);
    final drift = Offset(p.drift * math.pow(k, 1.3), p.fall * k * k);
    final alpha = 1 - Curves.easeIn.transform(((k - 0.3) / 0.7).clamp(0.0, 1.0));
    return Positioned(
      left: world.dx + drift.dx - p.rect.width / 2,
      top: world.dy + drift.dy - p.rect.height / 2,
      width: p.rect.width,
      height: p.rect.height,
      child: Opacity(
        opacity: alpha,
        child: Transform.rotate(
          angle: body.angle + p.spin * k,
          child: Transform.translate(
            offset: -p.rect.topLeft,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: _slipW,
                maxWidth: _slipW,
                minHeight: _slipH,
                maxHeight: _slipH,
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 纸条飞到屏幕中间展开成一张纸：写该次更新的内容与原因。
  Widget _sheet(AppLocalizations l10n, Map<String, dynamic> day) {
    final items = (day['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final date = day['date']?.toString() ?? '';
    final title = day['title']?.toString() ?? '';
    return GestureDetector(
      // 纸面上的点击不收纸。
      onTap: () {},
      child: CustomPaint(
        painter: const _SheetPainter(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(width: 10, height: 10, color: PhotoBox.seal),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      title.isEmpty ? date : '$date · $title',
                      style: const TextStyle(
                        color: PhotoBox.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(height: 2, color: PhotoBox.ink),
              const SizedBox(height: 10),
              Expanded(
                child: items.isEmpty
                    ? Text(
                        l10n.updateNoDetail,
                        style: const TextStyle(
                          color: PhotoBox.pencil,
                          fontSize: 13,
                        ),
                      )
                    : ListView.builder(
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final item = items[i];
                          final reason = item['reason']?.toString() ?? '';
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item['content']?.toString() ?? '',
                                  style: const TextStyle(
                                    color: PhotoBox.ink,
                                    fontSize: 14,
                                    height: 1.5,
                                  ),
                                ),
                                if (reason.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      l10n.updateReason(reason),
                                      style: const TextStyle(
                                        color: PhotoBox.pencil,
                                        fontSize: 12,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 喇叭口那个半平面：只有朝喇叭口外面的那一侧才画，纸就像从喇叭里滑出来。
class _MouthClipper extends CustomClipper<Path> {
  const _MouthClipper({required this.mouth, required this.dir});

  final Offset mouth;
  final Offset dir;

  @override
  Path getClip(Size size) {
    final n = Offset(-dir.dy, dir.dx);
    const far = 4000.0;
    final a = mouth + n * far;
    final b = mouth - n * far;
    return Path()
      ..addPolygon([a, b, b + dir * far, a + dir * far], true);
  }

  @override
  bool shouldReclip(_MouthClipper oldDelegate) =>
      oldDelegate.mouth != mouth || oldDelegate.dir != dir;
}

/// 纸条：左边是手撕的锯齿（刚从喇叭里吐出来的那一头）。
Path _slipPath(Size size) {
  final body = Path()..addRect(Rect.fromLTWH(6, 0, size.width - 6, size.height));
  final teeth = Path();
  const step = 8.0;
  for (double y = 0; y < size.height - 1; y += step) {
    teeth.addPolygon([
      Offset(6, y),
      Offset(0, y + step / 2),
      Offset(6, y + step),
    ], true);
  }
  return Path.combine(PathOperation.union, body, teeth);
}

/// 一层投影：越远越虚。
void _paperShadow(
  Canvas canvas,
  Path path,
  Offset offset,
  double blur,
  double alpha,
) {
  canvas.drawPath(
    path.shift(offset),
    Paint()
      ..color = const Color(0xff2a1c10).withValues(alpha: alpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
  );
}

class _SlipPainter extends CustomPainter {
  const _SlipPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = _slipPath(size);
    // 不描边：靠一近一远两层投影把叠在一起的纸分出前后。
    _paperShadow(canvas, path, const Offset(1.5, 2.5), 2.5, 0.42);
    _paperShadow(canvas, path, const Offset(4, 7), 7, 0.26);
    canvas.drawPath(path, Paint()..color = PhotoBox.photoBack);
  }

  @override
  bool shouldRepaint(_SlipPainter oldDelegate) => false;
}

/// 详情纸：整张纸，下沿手撕。
Path _sheetPath(Size size) {
  final body = Path()
    ..addRect(Rect.fromLTWH(0, 0, size.width, size.height - 7));
  final teeth = Path();
  const step = 14.0;
  for (double x = 0; x < size.width - 1; x += step) {
    teeth.addPolygon([
      Offset(x, size.height - 7),
      Offset(x + step / 2, size.height),
      Offset(x + step, size.height - 7),
    ], true);
  }
  return Path.combine(PathOperation.union, body, teeth);
}

class _SheetPainter extends CustomPainter {
  const _SheetPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = _sheetPath(size);
    // 同样不描边：纸和背后的虚化房间靠投影分开。
    _paperShadow(canvas, path, const Offset(2, 3), 3, 0.4);
    _paperShadow(canvas, path, const Offset(6, 10), 10, 0.28);
    canvas.drawPath(path, Paint()..color = PhotoBox.photoBack);
  }

  @override
  bool shouldRepaint(_SheetPainter oldDelegate) => false;
}
