import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_exception.dart';
import '../chat/letter_writing_model.dart';
import '../home/letter_cassette_controls.dart';
import 'character_edit_screen.dart';
import 'package:provider/provider.dart';

const _paper = Color(0xffeedfc1);
const _ink = Color(0xff4b3122);

Duration _paperMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
            (context.read<SettingsProvider?>()?.reduceMotion ?? false)
        ? Duration.zero
        : const Duration(milliseconds: 440);

class FriendPaperProp extends StatelessWidget {
  const FriendPaperProp({
    super.key,
    required this.label,
    required this.onTap,
    required this.crane,
    this.modelAt,
    this.drawFallback = true,
  });

  final String label;
  final VoidCallback onTap;
  final Future<String?> Function(Offset)? modelAt;
  final bool crane;
  final bool drawFallback;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final prop = Tooltip(
      message: label.isEmpty ? l10n.editFriend : label,
      child: Semantics(
        button: true,
        onTap: onTap,
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTap: modelAt == null ? onTap : null,
          onTapUp: modelAt == null ? null : (details) async {
            final target = await modelAt!(details.globalPosition);
            if (context.mounted && target == (crane ? 'crane' : 'scissors')) onTap();
          },
          child: drawFallback
              ? CustomPaint(
                  painter:
                      crane ? const _CranePainter(0) : const _ScissorsPainter(),
                )
              : const SizedBox.expand(),
        ),
      ),
    );
    return drawFallback && modelAt == null
        ? _PaintedPropTarget(crane: crane, child: prop)
        : prop;
  }
}

class _PaintedPropTarget extends SingleChildRenderObjectWidget {
  const _PaintedPropTarget({required this.crane, required super.child});
  final bool crane;

  @override
  RenderObject createRenderObject(BuildContext context) => _PropHitBox(crane);
  @override
  void updateRenderObject(BuildContext context, _PropHitBox renderObject) {
    renderObject.crane = crane;
  }
}

class _PropHitBox extends RenderProxyBox {
  _PropHitBox(this.crane);
  bool crane;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final inside = crane
        ? _CranePainter.facets(size, 0).any((face) => face.$1.contains(position))
        : _ScissorsPainter.contains(size, position);
    return inside && super.hitTest(result, position: position);
  }
}

Future<T?> _showPaperAction<T>(
  BuildContext context, {
  required Color shade,
  required Widget Function(Animation<double>) child,
  VoidCallback? onBarrierTap,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final view = navigator.overlay?.context.findRenderObject();
  final source = context.findRenderObject();
  final face =
      view is RenderBox && view.hasSize && source is RenderBox && source.hasSize
          ? source.localToGlobal(Offset.zero, ancestor: view) & source.size
          : null;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: onBarrierTap == null,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: shade,
    transitionDuration: _paperMotion(context),
    pageBuilder: (_, animation, __) {
      final content = child(animation);
      if (face == null) return content;
      return Stack(children: [
        if (onBarrierTap != null)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onBarrierTap,
            ),
          ),
        Positioned.fromRect(rect: face, child: content),
      ]);
    },
  );
}

Future<AICharacter?> openFriendPaperEdit(
  BuildContext context,
  AICharacter character, {
  LetterCassetteScene? cassetteScene,
  EditPaperScene? paperScene,
  ValueListenable<Rect?>? paperRect,
  Future<void> Function()? onDelete,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final tapeDismiss = ValueNotifier<VoidCallback?>(null);
  final result = await _showPaperAction<AICharacter>(
    context,
    // 编辑纸本身由 3D 场景渲染并已做背景处理；深色 barrier 会把整屏压暗。
    shade: Colors.transparent,
    onBarrierTap: () {
      final close = tapeDismiss.value;
      if (close != null) {
        close();
      } else {
        Navigator.of(context, rootNavigator: true).pop();
      }
    },
    child: (animation) => _FriendPaperEditor(
      character: character,
      saveLabel: l10n.save,
      unfold: animation,
      cassetteScene: cassetteScene,
      paperScene: paperScene,
      paperRect: paperRect,
      tapeDismiss: tapeDismiss,
      onDelete: onDelete,
    ),
  );
  tapeDismiss.dispose();
  return result;
}

class _FriendPaperEditor extends StatefulWidget {
  const _FriendPaperEditor({
    required this.character,
    required this.saveLabel,
    required this.unfold,
    required this.cassetteScene,
    required this.paperScene,
    required this.paperRect,
    required this.tapeDismiss,
    required this.onDelete,
  });

  final AICharacter character;
  final String saveLabel;
  final Animation<double> unfold;
  final LetterCassetteScene? cassetteScene;
  final EditPaperScene? paperScene;
  final ValueListenable<Rect?>? paperRect;
  final ValueNotifier<VoidCallback?> tapeDismiss;
  final Future<void> Function()? onDelete;

  @override
  State<_FriendPaperEditor> createState() => _FriendPaperEditorState();
}

class _FriendPaperEditorState extends State<_FriendPaperEditor>
    with SingleTickerProviderStateMixin {
  final _form = GlobalKey<CharacterEditScreenState>();
  final _stage = GlobalKey();
  bool _saving = false;
  late final AnimationController _tape = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  bool _tapeOpen = false;
  LetterCassettePose? _lastPose;
  /// 当前翻面弧度；由 CharacterEditScreen 的翻转动画逐帧写入。
  double _paperTurn = 0;
  /// 上次成功投影的纸面矩形；翻面逐帧回调发生在构建期间，不能现取 RenderBox。
  Offset? _paperCenter;
  double _paperWidth = 0;
  double _paperHeight = 0;
  double _formT = 1;
  bool _paperBack = false;

  @override
  void dispose() {
    if (_lastPose != null) widget.cassetteScene?.call(null);
    widget.paperScene?.call(null);
    widget.tapeDismiss.value = null;
    _tape.dispose();
    super.dispose();
  }

  void _setTape(bool open) {
    if (_saving || _tape.isAnimating || open == _tapeOpen) return;
    FocusScope.of(context).unfocus();
    setState(() => _tapeOpen = open);
    widget.tapeDismiss.value = open ? () => _setTape(false) : null;
    if (_paperMotion(context) == Duration.zero) {
      _tape.value = open ? 1 : 0;
    } else if (open) {
      _tape.forward();
    } else {
      _tape.reverse();
    }
  }

  /// 把 3D 纸定位到 Flutter 纸面所在处；翻面状态由 CharacterEditScreen 同步。
  void _projectPaper(Offset center, double width, double height, bool back,
      double turn, double formT) {
    _paperCenter = center;
    _paperWidth = width;
    _paperHeight = height;
    _formT = formT;
    widget.paperScene?.call((center: center, width: width, height: height,
        back: back, turn: turn, formT: formT));
  }

  /// 翻面动画期间从 CharacterEditScreen 回调进来，按当前纸面矩形重投影旋转。
  /// 只驱动 3D 场景，不 setState，避免在构建中触发重建。
  void _projectPaperTurn(double turn, bool toBack) {
    final center = _paperCenter;
    if (widget.paperScene == null || center == null || _paperWidth == 0) return;
    _projectPaper(center, _paperWidth, _paperHeight, toBack, turn, _formT);
  }

  void _projectTape(Offset center, double width, double lift) {
    final scene = widget.cassetteScene;
    if (scene == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _stage.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final pose = width == 0
          ? null
          : (center: box.localToGlobal(center), width: width, lift: lift);
      if (pose == _lastPose) return;
      _lastPose = pose;
      scene(pose);
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final profile = await _form.currentState?.saveLetterEdit();
    if (!mounted) return;
    if (profile != null && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(profile);
    } else {
      setState(() => _saving = false);
    }
  }

  Future<void> _cut() async {
    final onDelete = widget.onDelete;
    if (onDelete == null || _saving) return;
    FocusScope.of(context).unfocus();
    final deleted = await openFriendPaperCut(
      context,
      name: widget.character.name,
      onDelete: onDelete,
    );
    if (deleted && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopScope(
      canPop: !_saving,
      child: LayoutBuilder(
        builder: (context, box) {
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          final width = math.min(box.maxWidth, 460.0);
          final height = math.min(box.maxHeight * .85,
              math.max(96.0, box.maxHeight - keyboard - 25));
          final quillSize =
              math.min(122.0, math.min(width * .33, height * .30));

          final boxWidth = width * .94;
          final restWidth = math.min(
              math.min(boxWidth * .34, 133.0), height * .46);

          ({double formT, double lift, double progress, Offset center,
             Offset rest, double restWidth, double tapeWidth,
             RRect? hole, Matrix4 transform}) tapeMetrics() {
            final t = Curves.easeInOutCubic.transform(widget.unfold.value);
            final formT = ((t - .36) / .64).clamp(0.0, 1.0);
            final progress = _tape.value;
            final lift = progress * progress * (3 - 2 * progress);
            final rest = Offset(
              boxWidth - restWidth * .54 - 2,
              height - quillSize - restWidth * .35 - 8,
            );
            final center = Offset.lerp(
                rest, Offset(boxWidth / 2, height / 2), lift)!;
            final openWidth = math.min(boxWidth * .88, height * 1.13);
            final tapeWidth = restWidth + (openWidth - restWidth) * lift;
            final cassetteReady = formT > .60;
            // 洞以 3D 磁带中心为准，尺寸略大于外壳，避免纸边压住磁带。
            final hole = widget.cassetteScene != null && cassetteReady
                ? RRect.fromRectAndRadius(
                    Rect.fromCenter(
                        center: center,
                        width: tapeWidth * 1.06,
                        height: tapeWidth * .76),
                    Radius.circular(tapeWidth * .04))
                : null;
            // 照交友信纸：固定倾斜角与 3D 场景共用（draft.js EDIT_ANGLE=0.076），
            // 入场只做等比缩放、围绕中心；去掉多轴透视矩阵（与正交相机对不齐）。
            const editAngle = 0.076;
            final transform = Matrix4.identity()
              ..rotateZ(editAngle)
              ..scaleByDouble(.28 + .72 * formT, .20 + .80 * formT, 1, 1);
            return (formT: formT, lift: lift, progress: progress,
              center: center, rest: rest, restWidth: restWidth,
              tapeWidth: tapeWidth, hole: hole, transform: transform);
          }

          return Padding(
            padding: EdgeInsets.only(
                bottom: math.min(keyboard, math.max(0.0, box.maxHeight - 115))),
            child: Center(
              child: SizedBox(
                width: width * .94,
                height: height,
                child: CharacterEditScreen.letter(
                  key: _form,
                  character: widget.character,
                  sceneFaceWidth: widget.paperScene != null,
                  onPaperTurn: widget.paperScene == null
                      ? null
                      : (turn, toBack) {
                          _paperTurn = turn;
                          _paperBack = toBack;
                          _projectPaperTurn(turn, toBack);
                        },
                  layoutWithTape: (paper, voiceControls) => AnimatedBuilder(
                    animation: Listenable.merge(
                        [widget.unfold, _tape, TapeSilhouette.hull]),
                    builder: (context, child) {
                      final t =
                          Curves.easeInOutCubic.transform(widget.unfold.value);
                      final m = tapeMetrics();
                      final formT = m.formT, lift = m.lift;
                      final progress = m.progress, rest = m.rest;
                      final restWidth = m.restWidth;
                      final center = m.center, tapeWidth = m.tapeWidth;
                      final cassetteReady = formT > .60;
                      _projectTape(center, cassetteReady ? tapeWidth : 0, lift);
                      // 3D 磁带的真实轮廓（归一化、以 3D 画布为参照）换到舞台
                      // 局部坐标；拿不到就退回原来的矩形估算洞。
                      final hull = TapeSilhouette.hull.value;
                      final canvas = TapeSilhouette.canvasRect.value;
                      final stageBox = _stage.currentContext?.findRenderObject();
                      List<Offset>? hullLocal;
                      Path? tapeOutline;
                      if (hull != null && hull.length >= 3 && canvas != null &&
                          stageBox is RenderBox && stageBox.hasSize) {
                        final origin = stageBox.localToGlobal(Offset.zero);
                        final raw = [
                          for (final point in hull)
                            canvas.topLeft +
                                Offset(point.dx * canvas.width,
                                    point.dy * canvas.height) -
                                origin,
                        ];
                        tapeOutline = Path()..addPolygon(raw, true);
                        // 磁带外壳有厚度和圆角，投影凸包贴的是几何外沿；外扩 4px
                        // 才能把紧贴壳边的字一起挡住，否则边缘会漏出半行。
                        final cx = raw.map((p) => p.dx).reduce((a, b) => a + b) /
                            raw.length;
                        final cy = raw.map((p) => p.dy).reduce((a, b) => a + b) /
                            raw.length;
                        hullLocal = [
                          for (final point in raw)
                            Offset(
                              cx + (point.dx - cx) * 1.03,
                              cy + (point.dy - cy) * 1.05,
                            ),
                        ];
                      }
                      // 3D 纸定位到 Flutter 纸面处（dialog 坐标系 → 全局）。
                      if (widget.paperScene != null && formT > 0) {
                        final sb = _stage.currentContext?.findRenderObject();
                        if (sb is RenderBox && sb.hasSize) {
                          // 文字层整体绕舞台中心做 m.transform（rotateZ＋缩放）。纸面左右
                          // 留白不同（左 6%、右 14%，见下方 Positioned），纸心比舞台中心
                          // 偏左 4% 宽度；这段偏移经过同一个变换后再传给场景，3D 纸在
                          // 任何屏宽、入场缩放的任何一帧都贴着文字。
                          final offset = MatrixUtils.transformPoint(m.transform,
                              Offset((width * .06 - width * .14) / 2, 0));
                          final paperCenter = sb.localToGlobal(
                              sb.size.center(Offset.zero) + offset);
                          // 纸高取真实纸面高度（top:0/bottom:0 撑满 stage），
                          // 不再用 width*1.28 推算，否则纸只盖住中间一段。
                          _projectPaper(paperCenter, sb.size.width * .86,
                              sb.size.height, _paperBack, _paperTurn, formT);
                        }
                      }
                      return Stack(
                        key: _stage,
                        clipBehavior: Clip.none,
                        children: [
                          if (t < .80)
                            Positioned(
                              right: (width * .38) * t - width * .11,
                              bottom: height * .57 * t,
                              width: 70 + 45 * t,
                              height: 62 + 32 * t,
                              child: Opacity(
                                opacity: 1 - t * .72,
                                child: CustomPaint(painter: _CranePainter(t)),
                              ),
                            ),
                          Positioned.fill(
                            child: Offstage(
                              offstage: formT == 0,
                              child: ClipPath(
                                clipper: _EditCassetteCutout(
                                    m.hole, -.065 * (1 - lift), hullLocal),
                                clipBehavior: m.hole == null && hullLocal == null
                                    ? Clip.none
                                    : Clip.antiAliasWithSaveLayer,
                                child: ExcludeFocus(
                                  excluding: _tapeOpen || lift > 0,
                                  child: AbsorbPointer(
                                    absorbing: _tapeOpen || lift > 0,
                                    child: Transform(
                                      alignment: Alignment.center,
                                      transform: m.transform,
                                      child: Opacity(
                                          opacity: formT, child: child),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (cassetteReady && !_tapeOpen && lift == 0 &&
                              (widget.cassetteScene == null || tapeOutline != null))
                            Positioned.fromRect(
                              rect: tapeOutline?.getBounds() ?? Rect.fromCenter(
                                center: rest,
                                width: math.max(44, restWidth),
                                height: math.max(44, restWidth * .67),
                              ),
                              child: widget.cassetteScene == null
                                  ? TextButton(
                                      onPressed: () => _setTape(true),
                                      child: Text(l10n.voiceGroup),
                                    )
                                  : ClipPath(
                                      clipper: _CassetteTarget(tapeOutline!),
                                      child: Semantics(
                                        button: true,
                                        label: l10n.voiceGroup,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () => _setTape(true),
                                        ),
                                      ),
                                    ),
                            ),
                          if (cassetteReady && !_tapeOpen && lift == 0 && widget.onDelete != null)
                            Positioned(
                              left: 4,
                              bottom: -8,
                              width: quillSize * .82,
                              height: quillSize * .65,
                              child: FriendPaperProp(
                                label: l10n.deleteFriend,
                                onTap: _cut,
                                crane: false,
                              ),
                            ),
                          if (_tapeOpen && progress == 1)
                            Positioned.fromRect(
                              rect: Rect.fromCenter(
                                center: center.translate(0, -tapeWidth * .059),
                                width: tapeWidth * .88,
                                height: tapeWidth * .44,
                              ),
                              child: ColoredBox(
                                // 必须不透明：透明会让底下 Flutter 字段文字透出，
                                // 与面板文字重叠（截图里「聊天风格/声音」叠字）。
                                color: _paper,
                                child: LetterCassetteControls(
                                  onClose: () => _setTape(false),
                                  storageKey: 'edit-voice-controls',
                                  controls: voiceControls,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          top: 0,
                          bottom: 0,
                          left: width * .06,
                          right: width * .14,
                          // 有 3D 纸时背景透明，让场景里的纸透出；Flutter 只画文字。
                          child: DecoratedBox(
                            decoration: widget.paperScene == null
                                ? const BoxDecoration(
                                    color: _paper,
                                    image: DecorationImage(
                                      image: AssetImage(
                                          'assets/window_home/parchment.webp'),
                                      fit: BoxFit.cover,
                                      opacity: .32,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                          color: Color(0x66402a17),
                                          blurRadius: 16,
                                          offset: Offset(1, 8)),
                                    ],
                                  )
                                : const BoxDecoration(),
                            child: paper,
                          ),
                        ),
                        Positioned(
                          // 羽毛笔的笔尖与纸面 UI 错开，落到纸外右下角；保留一小段
                          // 在纸边上，用户仍能一眼看出它是保存入口。
                          bottom: -18,
                          right: width * .02,
                          width: quillSize,
                          height: quillSize,
                          child: WritingToolTarget(
                            inkBottle: false,
                            child: Tooltip(
                            message: widget.saveLabel,
                            child: Semantics(
                              button: true,
                              enabled: !_saving,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _saving ? null : _save,
                                child: const CustomPaint(
                                  painter: LetterWritingModel(
                                      inkBottle: false, enabled: true),
                                ),
                              ),
                            ),
                          )),
                        ),
                        if (_saving)
                          Positioned(
                            right: width * .02,
                            bottom: -10,
                            child: Semantics(
                              label: l10n.save,
                              child: const SizedBox.square(
                                dimension: 17,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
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
        },
      ),
    );
  }
}

class _CassetteTarget extends CustomClipper<Path> {
  const _CassetteTarget(this.outline);
  final Path outline;

  @override
  Path getClip(Size size) => outline.shift(-outline.getBounds().topLeft);

  @override
  bool shouldReclip(_CassetteTarget old) => old.outline != outline;
}

class _EditCassetteCutout extends CustomClipper<Path> {
  const _EditCassetteCutout(this.hole, this.angle, this.hull);

  final List<Offset>? hull;

  final RRect? hole;
  final double angle;

  @override
  Path getClip(Size size) {
    // The tilted sheet extends past its layout box. Only the cassette
    // opening should clip it, including during the crane unfolding.
    final surface = Path()
      ..addRect(Rect.fromLTWH(-4, -4, size.width + 8, size.height + 8));
    final points = hull;
    if (points != null) {
      return Path.combine(PathOperation.difference, surface, Path()..addPolygon(points, true));
    }
    final cutout = hole;
    if (cutout == null) return surface;
    final center = cutout.center;
    final transform = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..rotateZ(angle)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
    return Path.combine(PathOperation.difference, surface,
        (Path()..addRRect(cutout)).transform(transform.storage));
  }

  @override
  bool shouldReclip(_EditCassetteCutout oldClipper) =>
      oldClipper.hole != hole || oldClipper.angle != angle || oldClipper.hull != hull;
}

Future<bool> openFriendPaperCut(
  BuildContext context, {
  required String name,
  required Future<void> Function() onDelete,
}) async {
  return await _showPaperAction<bool>(
        context,
        shade: const Color(0x9920140b),
        child: (_) => _FriendPaperCutter(name: name, onDelete: onDelete),
      ) ??
      false;
}

double _cutHeight(int cut, double x) => .30 + .185 * cut + (x - .5) * .115;

class _FriendPaperCutter extends StatefulWidget {
  const _FriendPaperCutter({required this.name, required this.onDelete});

  final String name;
  final Future<void> Function() onDelete;

  @override
  State<_FriendPaperCutter> createState() => _FriendPaperCutterState();
}

class _FriendPaperCutterState extends State<_FriendPaperCutter> {
  int _cuts = 0;
  bool _deleting = false;
  String? _error;
  bool? _fromLeft;
  double? _tip;

  void _start(Offset p, Size size) {
    if (_deleting) return;
    final x = p.dx / size.width;
    final onLine = (p.dy - size.height * _cutHeight(_cuts, x)).abs() <= 22;
    _fromLeft = onLine && (x <= .15 || x >= .85) ? x < .5 : null;
    setState(() => _tip = _fromLeft == null ? null : x.clamp(0, 1).toDouble());
  }

  void _move(Offset p, Size size) {
    if (_fromLeft == null || _deleting) return;
    final x = (p.dx / size.width).clamp(0, 1).toDouble();
    if ((p.dy - size.height * _cutHeight(_cuts, x)).abs() > 27) {
      _resetGesture();
      return;
    }
    setState(() => _tip = x);
  }

  void _resetGesture() {
    _fromLeft = null;
    if (_tip != null) setState(() => _tip = null);
  }

  Future<void> _end() async {
    final x = _tip;
    final valid = x != null && (_fromLeft == true ? x >= .87 : x <= .13);
    _resetGesture();
    if (!valid || _deleting) return;
    setState(() {
      _cuts++;
      _error = null;
      _deleting = _cuts == 3;
    });
    if (!_deleting) return;
    try {
      final duration = _paperMotion(context);
      await Future.wait<void>(
          [widget.onDelete(), Future<void>.delayed(duration)]);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        final cause = error is DioException ? error.error : error;
        setState(() {
          _cuts = 2;
          _deleting = false;
          _error = cause is ApiException ? cause.message : l10n.deleteFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final duration = _paperMotion(context);
    return PopScope(
      canPop: !_deleting,
      child: Center(
        child: LayoutBuilder(builder: (context, limits) {
          final size = Size(math.min(330, limits.maxWidth * .75),
              math.min(330, limits.maxHeight * .55));
          return SizedBox(
            width: size.width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.deleteFriendConfirm(widget.name),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Color(0xffffefcd), fontSize: 14)),
                const SizedBox(height: 10),
                Semantics(
                  label: l10n.letterCutHint,
                  child: GestureDetector(
                    key: const ValueKey('friend-paper-cut'),
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (details) => _start(details.localPosition, size),
                    onPanUpdate: (details) =>
                        _move(details.localPosition, size),
                    onPanCancel: _resetGesture,
                    onPanEnd: (_) => _end(),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: _cuts.toDouble()),
                      duration: duration,
                      builder: (_, value, __) => CustomPaint(
                        size: size,
                        painter: _CutPaperPainter(
                          cuts: _cuts,
                          spread: value,
                          tip: _tip,
                          fromLeft: _fromLeft,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(l10n.letterCutHint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Color(0xffffefcd), fontSize: 13)),
                Semantics(
                  liveRegion: true,
                  child: Text(_error ?? l10n.letterCutProgress(_cuts),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Color(0xffffefcd), fontSize: 13)),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class _CutPaperPainter extends CustomPainter {
  const _CutPaperPainter({
    required this.cuts,
    required this.spread,
    required this.tip,
    required this.fromLeft,
  });

  final int cuts;
  final double spread;
  final double? tip;
  final bool? fromLeft;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    Offset point(int line, int index) {
      final x = index / 24;
      if (line == 0 || line == 4) return Offset(w * x, line == 0 ? 0 : h);
      final grain = cuts >= line && index != 0 && index != 24
          ? math.sin(index * 4.7) * 1.45
          : 0;
      return Offset(w * x, h * _cutHeight(line - 1, x) + grain);
    }

    final ink = Paint()
      ..color = const Color(0xff926747)
      ..strokeWidth = 1.5;
    for (var strip = 0; strip <= 3; strip++) {
      final path = Path()..moveTo(point(strip, 0).dx, point(strip, 0).dy);
      for (var i = 1; i <= 24; i++) {
        final p = point(strip, i);
        path.lineTo(p.dx, p.dy);
      }
      for (var i = 24; i >= 0; i--) {
        final p = point(strip + 1, i);
        path.lineTo(p.dx, p.dy);
      }
      path.close();
      final separation = math.min(spread, strip.toDouble());
      canvas.save();
      canvas.translate(
          (strip.isOdd ? -2.0 : 2.0) * separation, 7 * separation - 8 * spread);
      canvas.drawShadow(path, const Color(0xff503722), 2, false);
      canvas.drawPath(path, Paint()..color = _paper);
      if (strip == cuts && cuts < 3) {
        for (var i = 0; i < 24; i += 2) {
          canvas.drawLine(point(strip + 1, i), point(strip + 1, i + 1), ink);
        }
        if (tip case final x?) {
          final start = fromLeft == true ? 0.0 : 1.0;
          final stroke = Paint()
            ..color = _ink
            ..strokeWidth = 2.6;
          canvas.drawLine(Offset(w * start, h * _cutHeight(cuts, start)),
              Offset(w * x, h * _cutHeight(cuts, x)), stroke);
          canvas.save();
          canvas.translate(w * x - 20, h * _cutHeight(cuts, x) - 19);
          if (fromLeft == false) {
            canvas.translate(40, 0);
            canvas.scale(-1, 1);
          }
          const _ScissorsPainter().paint(canvas, const Size(40, 38));
          canvas.restore();
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_CutPaperPainter oldDelegate) =>
      cuts != oldDelegate.cuts ||
      spread != oldDelegate.spread ||
      tip != oldDelegate.tip ||
      fromLeft != oldDelegate.fromLeft;
}

class _CranePainter extends CustomPainter {
  const _CranePainter(this.open);
  final double open;

  static List<(Path, Color)> facets(Size size, double open) {
    final w = size.width, h = size.height;
    final fold = math.sin(open * math.pi / 2);
    final center = Offset(w * .52, h * .59);
    final head = Offset(w * .10, h * (.26 - .11 * fold));
    final neck = Offset(w * .34, h * .49);
    final tail = Offset(w * .92, h * (.29 - .14 * fold));
    final tipA = Offset(w * (.31 - .18 * fold), h * (.10 + .09 * fold));
    final tipB = Offset(w * (.72 + .17 * fold), h * (.87 - .09 * fold));
    (Path, Color) face(List<Offset> points, Color color) =>
        (Path()..addPolygon(points, true), color);
    return [
      face([center, tipA, Offset(w * .53, h * .40)], const Color(0xfff4dfaf)),
      face([neck, Offset(w * .22, h * .36), head], const Color(0xffd0a572)),
      face([center, neck, Offset(w * .22, h * .36), Offset(w * .46, h * .71)],
          const Color(0xfff6e7c3)),
      face([center, tail, Offset(w * .64, h * .68)], const Color(0xffdfbb88)),
      face([center, Offset(w * .46, h * .71), Offset(w * .64, h * .68)],
          const Color(0xffce9c56)),
      face([center, tipB, Offset(w * .64, h * .68)], const Color(0xffefcf9a)),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final (path, color) in facets(size, open)) {
      canvas.drawShadow(path, const Color(0xff574127), 1.7, false);
      canvas.drawPath(path, Paint()..color = color);
      canvas.drawPath(path, Paint()..color = const Color(0x55745030)
        ..strokeWidth = .65 ..style = PaintingStyle.stroke);
    }
  }

  @override
  bool shouldRepaint(_CranePainter oldDelegate) => open != oldDelegate.open;
}

class _ScissorsPainter extends CustomPainter {
  const _ScissorsPainter();

  static Path blade(int sign) => Path()..addPolygon([
    const Offset(-4, 1), Offset(25, sign * 12.0),
    Offset(19, sign * 6.0), Offset(-3, sign * 4.0),
  ], true);
  static Rect grip(int sign) =>
      Rect.fromCenter(center: Offset(-17, sign * 9.0), width: 16, height: 12);

  static bool contains(Size size, Offset position) {
    final delta = position - Offset(size.width * .51, size.height * .50);
    final c = math.cos(.58), s = math.sin(.58);
    final p = Offset(c * delta.dx - s * delta.dy, s * delta.dx + c * delta.dy);
    if (p.distance <= 2.7) return true;
    for (final sign in [-1, 1]) {
      final rim = Path()..fillType = PathFillType.evenOdd
        ..addOval(grip(sign).inflate(1.75))..addOval(grip(sign).deflate(1.75));
      final a = Offset(-4, sign * 2.0), v = Offset(-6, sign * 5.0);
      final d = p - a, t = (d.dx * v.dx + d.dy * v.dy) / v.distanceSquared;
      if (blade(sign).contains(p) || rim.contains(p) ||
          (t >= 0 && t <= 1 && (d - v * t).distance <= 2.5)) {
        return true;
      }
    }
    return false;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width * .51, size.height * .50);
    canvas.rotate(-.58);
    final steel = Paint()
      ..shader = const LinearGradient(colors: [
        Color(0xff514943),
        Color(0xffe8e2d6),
        Color(0xff8c8379),
      ]).createShader(const Rect.fromLTWH(-4, -15, 32, 28));
    for (final sign in [-1, 1]) {
      canvas.drawPath(blade(sign), steel);
      canvas.drawLine(
          Offset(-4, sign * 2.0),
          Offset(-10, sign * 7.0),
          Paint()
            ..color = const Color(0xff7b4534)
            ..strokeWidth = 5);
      canvas.drawOval(
          grip(sign),
          Paint()
            ..color = const Color(0xff974d3d)
            ..strokeWidth = 3.5
            ..style = PaintingStyle.stroke);
    }
    canvas.drawCircle(
        Offset.zero, 2.7, Paint()..color = const Color(0xff554b43));
    canvas.drawCircle(
        const Offset(-.5, -.5), 1, Paint()..color = const Color(0xffe7dace));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScissorsPainter oldDelegate) => false;
}

/// 信纸上的磁带：贴在纸面时是一枚扁贴纸，展开表单时厚度长出来变成一颗立体磁带。
