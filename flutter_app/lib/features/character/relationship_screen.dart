import "dart:math" as math;

import "package:flutter/material.dart";
import "../../services/api_client.dart";
import "../../widgets/index_card.dart";
import "../../widgets/photo_stack.dart";
import "package:ai_companion/l10n/app_localizations.dart";

String _relationTypeLabel(String value, AppLocalizations l10n) {
  switch (value) {
    case "对象/伴侣":
      return l10n.relationTypePartner;
    case "老公":
      return l10n.relationTypeHusband;
    case "闺蜜":
      return l10n.relationTypeBestie;
    case "兄弟":
      return l10n.relationTypeBro;
    case "死党":
      return l10n.relationTypeBuddy;
    case "家人":
      return l10n.relationTypeFamily;
    case "朋友":
      return l10n.relationTypeFriend;
    case "其他":
      return l10n.genderOther;
    default:
      return l10n.relationTypeOther;
  }
}

/// 关系网：每个角色一张拍立得，正面是头像与关系，背面写关系。
/// 「我的对象」不单独成卡——就是绕了红线、盖了朱砂印的那一张；没设就摆一张空白相纸。
///
/// 房间浮层的背景透明，房间由场景自己虚化，两三条麻绳横跨屏幕，
/// 照片用小木夹夹着垂下来；绳子固定不动，照片多了就沿着绳子拖。
class RelationshipScreen extends StatefulWidget {
  const RelationshipScreen({super.key});

  @override
  State<RelationshipScreen> createState() => _RelationshipScreenState();
}

class _RelationshipScreenState extends State<RelationshipScreen>
    with SingleTickerProviderStateMixin {
  static const _relationTypes = ["对象/伴侣", "老公", "闺蜜", "兄弟", "死党", "家人", "朋友", "其他"];
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];

  /// 翻开的那一张（索引）；null＝都正面朝上。
  int? _open;
  bool _openBack = false;

  /// 绳子浮层专用：照片从绳上飞到屏幕中间的那段动画。
  late final AnimationController _flyCtl;
  final Map<int, double> _drag = {};
  int? _dragRope;
  Offset _openCenter = Offset.zero;
  double _openWidth = 104;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _flyCtl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 220),
    )..addStatusListener((status) {
        // 落到屏幕中间之后才翻面。
        if (status == AnimationStatus.completed &&
            mounted &&
            _open != null &&
            !_openBack &&
            !_closing) {
          setState(() => _openBack = true);
        }
      });
    _load();
  }

  @override
  void dispose() {
    _flyCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final data = await ApiClient().getRelationships();
      if (!mounted) return;
      setState(() {
        _items = ((data["relationships"] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loading = false;
      });
    } catch (e) {
      final l10n = AppLocalizations.of(context)!;
      setState(() { _error = l10n.relationLoadFail(e.toString()); _loading = false; });
    }
  }

  bool get _hasPartner => _items.any((i) => i["is_partner"] == true);

  String _caption(Map<String, dynamic> item, AppLocalizations l10n) {
    return _relationTypeLabel(item["relation_type"] as String? ?? "朋友", l10n);
  }

  List<String> _typesFor(Map<String, dynamic> item) {
    final types = List<String>.from(_relationTypes);
    final current = item["relation_type"] as String?;
    if (current != null && !types.contains(current)) types.add(current);
    return types;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _ropeScaffold(l10n);
  }

  void _openRope(int index, Offset center, double width) {
    if (_open != null) return;
    setState(() {
      _open = index;
      _openBack = false;
      _openCenter = center;
      _openWidth = width;
      _closing = false;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _flyCtl.value = 1;
    } else {
      _flyCtl.forward(from: 0);
    }
  }

  void _closeRope({bool reload = false}) {
    if (_open == null || _closing) return;
    _closing = true;
    setState(() => _openBack = false);
    // 先翻回正面，再飞回绳子上。
    Future<void>.delayed(const Duration(milliseconds: 380), () async {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _flyCtl.value = 0;
      } else {
        await _flyCtl.reverse();
      }
      if (!mounted) return;
      _closing = false;
      setState(() => _open = null);
      if (reload) _load();
    });
  }

  /// 点绳子以外的空白处：收起整层浮层（房间随之撤掉虚化）。
  void _dismissOverlay() {
    if (_open != null) return;
    Navigator.of(context).maybePop();
  }

  Widget _ropeScaffold(AppLocalizations l10n) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          children: [
            if (_loading)
              const Center(
                child: CircularProgressIndicator(color: PhotoBox.photo),
              )
            else if (_error != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  decoration: BoxDecoration(
                    color: PhotoBox.photoBack,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PencilNote(text: _error!),
                      const SizedBox(height: 12),
                      RelationSlip(label: l10n.retry, selected: false, onTap: _load),
                    ],
                  ),
                ),
              )
            else
              _ropeBoard(l10n),
            _ropeTitle(l10n),
            _ropeHints(l10n),
            if (_open != null && _open! < _items.length) _ropeFlying(l10n),
          ],
        ),
      ),
    );
  }

  Widget _ropeTitle(AppLocalizations l10n) => Positioned(
        top: 6,
        left: 0,
        right: 0,
        child: Center(
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: PhotoBox.page,
                borderRadius: BorderRadius.circular(2),
                boxShadow: const [
                  BoxShadow(
                    color: PhotoBox.shadowSoft,
                    offset: Offset(0, 3),
                    blurRadius: 8,
                  ),
                ],
              ),
              child: Text(
                l10n.relationNetwork,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.5,
                  color: PhotoBox.ink,
                ),
              ),
            ),
          ),
        ),
      );

  Widget _ropeHints(AppLocalizations l10n) {
    const style = TextStyle(
      fontSize: 11.5,
      height: 1.5,
      letterSpacing: 0.3,
      color: Color(0xe6fbf7ec),
      shadows: [Shadow(color: Color(0x99000000), blurRadius: 6)],
    );
    return Positioned(
      left: 0,
      right: 0,
      bottom: 8,
      child: IgnorePointer(
        child: Column(
          children: [
            Text(l10n.relationFlipHint, textAlign: TextAlign.center, style: style),
            Text(l10n.relationDragHint, textAlign: TextAlign.center, style: style),
          ],
        ),
      ),
    );
  }

  /// 绳子固定不动（比屏幕长，两头伸出屏幕外），照片沿绳子排开；
  /// 一条绳挂不下的照片靠拖动沿绳子滑，绳子本身不跟着动。
  Widget _ropeBoard(AppLocalizations l10n) {
    return LayoutBuilder(builder: (context, bounds) {
      final size = Size(bounds.maxWidth, bounds.maxHeight);
      final blank = _hasPartner ? 0 : 1;
      final total = _items.length + blank;
      if (total == 0) return const SizedBox.shrink();
      final ropes = total <= 4 ? 1 : (total <= 8 ? 2 : 3);
      final per = (total / ropes).ceil();
      final cardW = math.min(104.0, (size.width - 64) / 4);
      final pitch = cardW + 14;
      final cardH = cardW + 62;
      final slot = (size.height - 96) / ropes;
      const sag = 22.0;
      final tops = <double>[];
      final mins = <double>[];
      final children = <Widget>[];
      for (var r = 0; r < ropes; r++) {
        final start = r * per;
        final end = math.min(total, start + per);
        final count = end - start;
        if (count <= 0) continue;
        final contentW = count * pitch;
        final span = math.max(size.width * 1.5, contentW + 160);
        final left0 = contentW <= size.width ? (size.width - contentW) / 2 : 12.0;
        final top = 44 + r * slot + (slot - cardH) / 2;
        final minDrag = math.min(0.0, size.width - 12 - (left0 + contentW));
        tops.add(top);
        mins.add(minDrag);
        children.add(Positioned(
          left: -(span - size.width) / 2 - 240,
          top: top - 3,
          child: RopeArc(span: span, sag: sag),
        ));
        for (var i = start; i < end; i++) {
          final isBlank = blank == 1 && i == 0;
          final item = isBlank ? null : _items[i - blank];
          final cx = left0 +
              pitch / 2 +
              (i - start) * pitch +
              (_drag[r] ?? 0).clamp(minDrag, 0.0);
          final ry = top + ropeSagAt(cx + (span - size.width) / 2, span, sag);
          children.add(Positioned(
            left: cx - cardW / 2,
            top: ry + 4,
            child: isBlank
                ? Polaroid(
                    name: l10n.ppLocNotSet,
                    caption: l10n.relationMyPartner,
                    blank: true,
                    taped: false,
                    width: cardW,
                    angle: -0.03,
                  )
                : Polaroid(
                    key: ValueKey('relation-photo:${item!["character_id"]}'),
                    name: item["name"] as String? ?? "AI",
                    imageUrl: item["avatar_url"] as String?,
                    caption: _caption(item, l10n),
                    note: (item["relationship_summary"] as String? ?? "").trim(),
                    sealed: item["is_partner"] == true,
                    sealMark: l10n.relationSealMark,
                    taped: false,
                    width: cardW,
                    angle: ((i % 3) - 1) * 0.03,
                    onTap: () => _openRope(
                      i - blank,
                      Offset(cx, ry + 4 + cardH / 2),
                      cardW,
                    ),
                  ),
          ));
          children.add(Positioned(
            left: cx - 4.75,
            top: ry - 11,
            child: const IgnorePointer(child: Clothespin()),
          ));
        }
      }
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 点绳子以外的空白处收起（照片自己吃掉点击，不会误关）。
        onTap: _dismissOverlay,
        onPanStart: (detail) {
          _dragRope = null;
          for (var r = 0; r < tops.length; r++) {
            if (detail.localPosition.dy >= tops[r] - 40 &&
                detail.localPosition.dy <= tops[r] + cardH + 40) {
              _dragRope = r;
              break;
            }
          }
        },
        onPanUpdate: (detail) {
          final r = _dragRope;
          if (r == null || r >= mins.length) return;
          setState(() {
            _drag[r] = ((_drag[r] ?? 0) + detail.delta.dx).clamp(mins[r], 0.0);
          });
        },
        child: Stack(children: children),
      );
    });
  }

  /// 被摘下来的那张：先从绳上飞到屏幕中间（同时变大摆正），落位后翻到背面。
  Widget _ropeFlying(AppLocalizations l10n) {
    final item = _items[_open!];
    return LayoutBuilder(builder: (context, bounds) {
      final size = Size(bounds.maxWidth, bounds.maxHeight);
      final bigW = math.min(300.0, size.width - 40);
      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closeRope,
              child: const ColoredBox(color: Color(0x402a1c10)),
            ),
          ),
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _flyCtl,
              builder: (context, _) {
                final t = Curves.easeOutCubic.transform(_flyCtl.value);
                final dx = (_openCenter.dx - size.width / 2) * (1 - t);
                final dy = (_openCenter.dy - size.height / 2) * (1 - t);
                return Align(
                  alignment: Alignment.center,
                  child: Transform.translate(
                    offset: Offset(dx, dy),
                    child: GestureDetector(
                      // 相纸上的点击不穿透到「点空白收起」。
                      onTap: () {},
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: size.height * 0.78,
                        ),
                        child: SingleChildScrollView(
                          child: Polaroid(
                            name: item["name"] as String? ?? "AI",
                            imageUrl: item["avatar_url"] as String?,
                            caption: _caption(item, l10n),
                            sealed: item["is_partner"] == true,
                            sealMark: l10n.relationSealMark,
                            taped: false,
                            flipped: _openBack,
                            width: _openWidth + (bigW - _openWidth) * t,
                            back: _RelationBack(
                              item: item,
                              types: _typesFor(item),
                              onSaved: () => _closeRope(reload: true),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    });
  }
}

/// 相纸背面：八枚关系纸签 + 红线（我的对象）+ 铅笔描述 + 火漆章保存。
class _RelationBack extends StatefulWidget {
  const _RelationBack({
    required this.item,
    required this.types,
    required this.onSaved,
  });

  final Map<String, dynamic> item;
  final List<String> types;
  final VoidCallback onSaved;

  @override
  State<_RelationBack> createState() => _RelationBackState();
}

class _RelationBackState extends State<_RelationBack> {
  late String _type;
  late bool _isPartner;
  late final TextEditingController _summaryCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _type = widget.item["relation_type"] as String? ?? "朋友";
    _isPartner = widget.item["is_partner"] == true;
    _summaryCtrl = TextEditingController(
      text: widget.item["relationship_summary"] as String? ?? "",
    );
  }

  @override
  void dispose() {
    _summaryCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final charId = widget.item["character_id"] as int;
      await ApiClient().updateRelationship(charId, {
        "relation_type": _type,
        "is_partner": _isPartner,
        "relationship_summary": _summaryCtrl.text.trim(),
      });
      if (mounted) widget.onSaved();
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.relationSaveFail(e.toString()))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.relationSetTitle(widget.item["name"].toString()),
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
            color: PhotoBox.ink,
          ),
        ),
        const SizedBox(height: 8),
        const CardRuling(indent: 0),
        const SizedBox(height: 12),
        Text(
          l10n.relationTypeLabel,
          style: const TextStyle(fontSize: 11.5, letterSpacing: 0.6, color: PhotoBox.pencil),
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final type in widget.types)
              RelationSlip(
                key: ValueKey('relation-type:$type'),
                label: _relationTypeLabel(type, l10n),
                selected: _type == type,
                onTap: () => setState(() => _type = type),
              ),
          ],
        ),
        const SizedBox(height: 16),
        RelationSlip(
          key: const ValueKey('relation-partner'),
          label: l10n.relationIsPartner,
          selected: _isPartner,
          accents: true,
          onTap: () => setState(() => _isPartner = !_isPartner),
        ),
        const SizedBox(height: 5),
        PencilNote(text: l10n.relationIsPartnerHint, align: TextAlign.left),
        const SizedBox(height: 16),
        Text(
          l10n.relationDescOptional,
          style: const TextStyle(fontSize: 11.5, letterSpacing: 0.6, color: PhotoBox.pencil),
        ),
        const SizedBox(height: 4),
        PencilLinesField(
          controller: _summaryCtrl,
          hintText: l10n.relationDescHint,
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: PencilNote(text: l10n.relationSealHint, align: TextAlign.left),
            ),
            const SizedBox(width: 10),
            WaxSealButton(
              label: l10n.save,
              busy: _saving,
              onStamped: _save,
            ),
          ],
        ),
      ],
    );
  }
}
