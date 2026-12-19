import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

bool get roomSurfaceAvailable => true;

/// Only bundled room documents use this bridge. Remote plugin pages cannot use it.
class RoomSurfaceController {
  String? _html;
  web.HTMLIFrameElement? _frame;
  late void Function(String) _onMessage;

  Future<void> initialize(void Function(String) onMessage) async {
    _onMessage = onMessage;
  }

  Future<void> loadHtmlString(String html) async {
    final origin = jsonEncode(web.window.location.origin);
    final bridge = '''<script>
    window.RoomBridge = {postMessage(value) { parent.postMessage({roomEvent:value}, $origin); }};
    addEventListener('message', event => {
      if (event.source === parent && event.origin === $origin &&
          typeof event.data?.roomCommand === 'string') (0,eval)(event.data.roomCommand);
    });
    </script>''';
    _html = html.replaceFirst('<head>', '<head>$bridge');
    _frame?.srcdoc = _html!.toJS;
  }

  Future<void> runJavaScript(String code) async {
    // Sandboxed srcdoc has an opaque origin, so its targetOrigin must be '*'.
    _frame?.contentWindow?.postMessage(
        {'roomCommand': code}.jsify(), '*'.toJS);
  }
}

class RoomSurfaceView extends StatefulWidget {
  const RoomSurfaceView(
      {super.key,
      required this.controller,
      this.gestureRecognizers = const {}});
  final RoomSurfaceController controller;
  final Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers;

  @override
  State<RoomSurfaceView> createState() => _RoomSurfaceViewState();
}

class _RoomSurfaceViewState extends State<RoomSurfaceView> {
  late final JSFunction _listener = ((web.MessageEvent event) {
    final controller = widget.controller;
    final source = controller._frame?.contentWindow;
    // The exact WindowProxy check binds opaque-origin messages to this bundled frame.
    if (source == null ||
        event.source != source ||
        (event.origin != web.window.location.origin && event.origin != 'null')) {
      return;
    }
    final data = event.data.dartify();
    if (data is Map && data['roomEvent'] is String) {
      controller._onMessage(data['roomEvent'] as String);
    }
  }).toJS;

  @override
  void initState() {
    super.initState();
    web.window.addEventListener('message', _listener);
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _listener);
    widget.controller._frame = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
        tagName: 'iframe',
        onElementCreated: (element) {
          final frame = element as web.HTMLIFrameElement;
          frame.title = 'AMBRACE 3D';
          frame.style.border = '0';
          frame.style.width = '100%';
          frame.style.height = '100%';
          frame.setAttribute('sandbox', 'allow-scripts allow-same-origin');
          widget.controller._frame = frame;
          if (widget.controller._html case final html?) {
            frame.srcdoc = html.toJS;
          }
        },
      );
}
