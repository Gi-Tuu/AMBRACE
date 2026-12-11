import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../home/room_surface.dart';

import '../../l10n/app_localizations.dart';
import '../home/room_pointer_gate_io.dart'
    if (dart.library.html) '../home/room_pointer_gate_web.dart' as room_pointer;

enum LedgerPage {
  login('page:'),
  registration('registrationPage:'),
  pairing('pairingPage:'),
  setup('setupPage:');

  const LedgerPage(this.messagePrefix);
  final String messagePrefix;
}

/// Offline porch. Only presentation state crosses the WebView bridge.
class EntranceDoor extends StatefulWidget {
  const EntranceDoor({
    super.key,
    required this.opening,
    this.closeUp = false,
    this.onMailbox,
    this.mailboxLabel,
    this.ledgerLabel = '',
    this.reading = false,
    this.page = LedgerPage.login,
    this.pageIndex = 0,
    this.still = false,
    this.onLedger,
    this.onLeaveLedger,
    this.sheet,
  });

  final Animation<double> opening;
  final bool closeUp;
  final VoidCallback? onMailbox;
  final String? mailboxLabel;
  final String ledgerLabel;
  final bool reading;
  final LedgerPage page;
  final int pageIndex;
  final bool still;
  final VoidCallback? onLedger;
  final VoidCallback? onLeaveLedger;
  final Widget? sheet;
  static const passageDuration = Duration(milliseconds: 2550);

  @override
  State<EntranceDoor> createState() => _EntranceDoorState();
}

class _EntranceDoorState extends State<EntranceDoor> {
  RoomSurfaceController? _web;
  Timer? _timeout;
  bool _ready = false;
  Rect? _page;
  bool _useFallback = !roomSurfaceAvailable;
  bool _dark = false;

  @override
  void initState() {
    super.initState();
    if (!_useFallback) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final web = RoomSurfaceController();
      await web.initialize((message) {
        if (!mounted || _web != web) return;
        switch (message) {
          case 'ready':
            _timeout?.cancel();
            setState(() => _ready = true);
            unawaited(_sync(enter: widget.closeUp));
          case 'failed':
            _fallback();
          case 'ledger':
            if (!widget.reading && !widget.closeUp) widget.onLedger?.call();
          case final payload when payload.startsWith(widget.page.messagePrefix):
            if (widget.reading && !widget.closeUp) {
              final coords =
                  jsonDecode(payload.substring(payload.indexOf(':') + 1))
                      as List<dynamic>;
              if (coords.length == 4 &&
                  coords.every((v) => v is num && v.isFinite)) {
                final r = coords.cast<num>().map((v) => v.toDouble()).toList();
                setState(() => _page = Rect.fromLTRB(r[0], r[1], r[2], r[3]));
              }
            }
          case 'mail':
            if (!widget.closeUp) widget.onMailbox?.call();
        }
      });
      const dir = 'assets/window_home';
      final scripts = await Future.wait([
        rootBundle.loadString('$dir/three.min.js'),
        rootBundle.loadString('assets/scene_materials/model_hits.js'),
        rootBundle.loadString('assets/scene_materials/finishes.js'),
        rootBundle.loadString('assets/scene_materials/window_light.js'),
        rootBundle.loadString('$dir/porch.js'),
      ]);
      final maps = <String, String>{};
      for (final name in ['walnut-color', 'plaster-color', 'walnut-normal', 'walnut-rough']) {
        final data = await rootBundle.load('$dir/$name.webp');
        maps[name] =
            'data:image/webp;base64,${base64Encode(Uint8List.sublistView(data))}';
      }
      if (!mounted) return;
      setState(() => _web = web);
      _timeout = Timer(const Duration(seconds: 12), _fallback);
      await web.loadHtmlString('''<!doctype html><html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>*{box-sizing:border-box}html,body,canvas{width:100%;height:100%;margin:0;display:block;overflow:hidden}
body{background:#776b57}button{position:absolute;transform:translate(-50%,-50%);background:transparent;border:0;pointer-events:none}
button:focus-visible{outline:2px solid #ffdf8a}</style></head>
<body><canvas></canvas><button hidden></button><button id="ledger" hidden></button><script>${scripts.first}</script>
<script>const porchMaps=${jsonEncode(maps)};try{${scripts.skip(1).join('\n')}}catch(e){window.RoomBridge?.postMessage('failed')}</script></body></html>''');
    } catch (e) {
      debugPrint('Porch load failed: $e');
      _fallback();
    }
  }

  void _fallback() {
    _timeout?.cancel();
    if (!mounted) return;
    setState(() {
      _ready = false;
      _useFallback = true;
      _web = null;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dark = Theme.of(context).brightness == Brightness.dark;
    if (_ready) unawaited(_sync());
  }

  @override
  void didUpdateWidget(EntranceDoor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reading != widget.reading) {
      _page = null;
      room_pointer.setRoomPointerEnabled(!widget.reading);
    }
    final turning = widget.page != oldWidget.page;
    if (turning) _page = null;
    final entering = widget.closeUp && !oldWidget.closeUp;
    if (_ready &&
        (turning ||
            entering ||
            oldWidget.reading != widget.reading ||
            oldWidget.still != widget.still ||
            oldWidget.ledgerLabel != widget.ledgerLabel ||
            oldWidget.mailboxLabel != widget.mailboxLabel ||
            (oldWidget.onMailbox == null) != (widget.onMailbox == null))) {
      unawaited(_sync(enter: entering));
    }
  }

  Future<void> _sync({bool enter = false}) async {
    final l10n = AppLocalizations.of(context)!;
    final enabled = widget.onLedger != null && !widget.closeUp;
    try {
      await _web?.runJavaScript('window.porchState?.($_dark,$enabled,'
          '${jsonEncode(widget.mailboxLabel ?? '')},${enter ? widget.opening.value : 'null'},'
          '${widget.reading},${jsonEncode(widget.ledgerLabel)},${widget.still},'
          '${EntranceDoor.passageDuration.inMilliseconds},${jsonEncode(widget.page.messagePrefix)},${widget.pageIndex},'
          '${jsonEncode(l10n.register)},${jsonEncode(l10n.serverIdentityTitle)},${jsonEncode(l10n.entranceSetup)})');
    } catch (e) {
      debugPrint('Porch load failed: $e');
      _fallback();
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, bounds) {
      final size = bounds.biggest;
      final reading = widget.reading && !widget.closeUp;
      final rect = _page;
      final page = rect == null ? null : Rect.fromLTRB(rect.left * size.width,
          rect.top * size.height, rect.right * size.width, rect.bottom * size.height);
      if (_useFallback) {
        final l = AppLocalizations.of(context)!;
        return Center(child: TextButton.icon(icon: const Icon(Icons.refresh),
          label: Text('${l.loadFailed} · ${l.retry}'), onPressed: () {
            setState(() { _useFallback = false; _page = null; });
            unawaited(_load());
          }));
      }
      return Stack(fit: StackFit.expand, children: [
        if (_web case final web?)
          IgnorePointer(
              ignoring: reading, child: RoomSurfaceView(controller: web)),
        if (!_ready)
          ColoredBox(
              color: _dark ? const Color(0xff40392f) : const Color(0xffb7a78c)),
        if (reading)
          GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: widget.onLeaveLedger),
        if (reading && widget.sheet != null)
          Positioned.fromRect(
              rect: page ?? (Offset.zero & size),
              child: Offstage(
                  offstage: page == null,
                  child: ColoredBox(
                      color: Colors.transparent,
                      child: ExcludeFocus(
                          excluding: page == null, child: widget.sheet!)))),
      ]);
    });
  }

}
