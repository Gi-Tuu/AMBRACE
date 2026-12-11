import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

bool get roomSurfaceAvailable => WebViewPlatform.instance != null;

class RoomSurfaceController {
  final _controller = WebViewController();

  Future<void> initialize(void Function(String) onMessage) async {
    await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _controller.setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (request) {
        final scheme = Uri.tryParse(request.url)?.scheme;
        return scheme == 'data' || scheme == 'about'
            ? NavigationDecision.navigate
            : NavigationDecision.prevent;
      },
    ));
    await _controller.addJavaScriptChannel('RoomBridge',
        onMessageReceived: (message) => onMessage(message.message));
  }

  Future<void> loadHtmlString(String html) => _controller.loadHtmlString(html);
  Future<void> runJavaScript(String code) => _controller.runJavaScript(code);
}

class RoomSurfaceView extends StatelessWidget {
  const RoomSurfaceView(
      {super.key,
      required this.controller,
      this.gestureRecognizers = const {}});
  final RoomSurfaceController controller;
  final Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers;

  @override
  Widget build(BuildContext context) => WebViewWidget(
      controller: controller._controller,
      gestureRecognizers: gestureRecognizers);
}
