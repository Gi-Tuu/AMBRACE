// 小家独立房间 3D 视图：复用主页书房的 WebView + Three.js 方案。
// 与书房共用纹理资源，随应用离线加载。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/settings_provider.dart';
import 'home_visual_models.dart';

const _assets = 'assets/life_room3d';

/// 组装房间 3D 页面文档：把 three.min.js / room.js 内联进 HTML，
/// 避免 file:// 与资源路径问题（与主页书房同法）。
@visibleForTesting
Future<String> buildLifeRoomDocument() async {
  final parts = await Future.wait([
    for (final file in ['room.html', 'three.min.js', 'pets.js', 'room.js'])
      rootBundle.loadString('$_assets/$file'),
  ]);
  final maps = [
    for (final room in ['living', 'bedroom', 'kitchen', 'bathroom'])
      'window-$room.webp',
    'bindings.webp',
    for (final material in ['walnut', 'linen', 'plaster', 'floor'])
      for (final channel in ['color', 'normal', 'rough'])
        '$material-$channel.webp',
  ];
  final textures = Map<String, String>.fromEntries(await Future.wait([
    for (final name in maps)
      () async {
        final directory =
            name.startsWith('window-') ? _assets : 'assets/window_home';
        final bytes = await rootBundle.load('$directory/$name');
        final data =
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
        return MapEntry(name, 'data:image/webp;base64,${base64Encode(data)}');
      }(),
  ]));
  return parts[0]
      .replaceFirst(
          '<script src="three.min.js"></script>',
          '<script>window.lifeRoomTextures=${jsonEncode(textures)};</script>'
              '<script>${parts[1]}</script>')
      .replaceFirst(
          '<script src="pets.js"></script>', '<script>${parts[2]}</script>')
      .replaceFirst(
          '<script src="room.js"></script>', '<script>${parts[3]}</script>');
}

/// 小家单间 3D 视图。房间家具由调用方按后端 life-home 布局传入。
class LifeRoom3DView extends StatefulWidget {
  const LifeRoom3DView({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.furniture,
    this.petSpecies = const [],
    required this.onBack,
    required this.onFurniture,
    this.tapBlankToLeave = false,
  });

  final String roomId;
  final String roomName;
  final List<Furniture> furniture;
  final List<String> petSpecies;
  final VoidCallback onBack;
  final bool tapBlankToLeave;
  final ValueChanged<Furniture> onFurniture;

  @override
  State<LifeRoom3DView> createState() => _LifeRoom3DViewState();
}

class _LifeRoom3DViewState extends State<LifeRoom3DView>
    with WidgetsBindingObserver {
  static Future<String>? _document;
  WebViewController? _web;
  Timer? _startup;
  bool _ready = false, _fallback = false, _busy = false, _background = false;
  String _configuration = '';
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (WebViewPlatform.instance == null) {
      _fallback = true;
    } else {
      unawaited(_start());
    }
  }

  Future<void> _start() async {
    try {
      final web = WebViewController();
      _web = web;
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final scheme = Uri.tryParse(request.url)?.scheme;
          return scheme == 'data' || scheme == 'about'
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ));
      await web.addJavaScriptChannel('RoomBridge',
          onMessageReceived: (m) => unawaited(_message(m.message)));
      final html = await (_document ??= buildLifeRoomDocument());
      if (mounted) {
        _startup = Timer(const Duration(seconds: 15), _fail);
        await web.loadHtmlString(html);
      }
    } catch (_) {
      _document = null;
      _fail();
    }
  }

  void _fail() {
    if (mounted) setState(() => _fallback = true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(LifeRoom3DView old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final l = AppLocalizations.of(context)!;
    _visible = TickerMode.valuesOf(context).enabled;
    // 未包裹 Provider 的兜底（与 homeMaybeReduceMotion 同口径），测试/嵌入场景不崩。
    bool reduceMotion = false;
    try {
      reduceMotion =
          Provider.of<SettingsProvider>(context, listen: false).reduceMotion;
    } catch (_) {}
    final still = reduceMotion || MediaQuery.disableAnimationsOf(context);
    final config = jsonEncode({
      'room': widget.roomId,
      'roomName': widget.roomName,
      'night': Theme.of(context).brightness == Brightness.dark,
      'still': still,
      'hint': l.room3dHint,
      'townDoorLabel': l.roomTownDoor,
      'tapBlankToLeave': widget.tapBlankToLeave,
      'pets': [
        for (final species in widget.petSpecies) {'species': species},
      ],
      'furniture': [
        for (final f in widget.furniture)
          {
            'key': f.key,
            'name': f.name,
            'gx': f.gx,
            'gy': f.gy,
            'gw': f.gw,
            'gh': f.gh,
            'rotation': f.rotation,
            'action': f.action,
          }
      ],
    });
    if (config != _configuration) {
      _configuration = config;
      if (_ready) _js('roomConfigure($_configuration)');
    }
    _pause();
  }

  void _js(String command) {
    if (_ready && !_fallback) {
      unawaited(_web!.runJavaScript(command).catchError((Object _) => _fail()));
    }
  }

  void _pause() => _js('roomPause(${!_visible || _background})');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    _pause();
  }

  Future<void> _message(String event) async {
    if (!mounted || _fallback) return;
    if (event == 'ready') {
      if (_ready) return;
      _startup?.cancel();
      setState(() => _ready = true);
      _js('roomConfigure($_configuration)');
      _pause();
      return;
    }
    if (event == 'failed') {
      _fail();
      return;
    }
    if (_busy || !_visible || _background) return;
    if (event == 'back') {
      widget.onBack();
      return;
    }
    if (event == 'town-door' && widget.roomId == 'living') {
      await _showTownDoor();
      return;
    }
    if (event.startsWith('furniture:')) {
      final key = event.substring('furniture:'.length);
      Furniture? hit;
      for (final f in widget.furniture) {
        if (f.key == key) {
          hit = f;
          break;
        }
      }
      if (hit == null) return;
      _busy = true;
      try {
        widget.onFurniture(hit);
      } finally {
        _busy = false;
      }
    }
  }

  Future<void> _showTownDoor() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    _busy = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.roomTownDoor),
          content: Text(l10n.roomTownUnavailable),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.close),
            ),
          ],
        ),
      );
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _startup?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_fallback) {
      // 无 WebView / 加载失败：退回原生家具列表，功能不丢。
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: widget.tapBlankToLeave ? widget.onBack : null,
        child: ListView(
          children: [
            if (widget.roomId == 'living')
              ListTile(
                leading: const Icon(Icons.door_front_door_outlined),
                title: Text(AppLocalizations.of(context)!.roomTownDoor),
                onTap: _showTownDoor,
              ),
            for (final f in widget.furniture)
              ListTile(
                title: Text(f.name.isEmpty ? f.key : f.name),
                onTap: () => widget.onFurniture(f),
              ),
          ],
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_web != null)
          WebViewWidget(
            controller: _web!,
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)
            },
          ),
        if (!_ready)
          const ColoredBox(
            color: Color(0xff2a221a),
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }
}
