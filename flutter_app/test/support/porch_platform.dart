import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

late JavaScriptChannelParams _bridge;
void sendPorchMessage(String value) =>
    _bridge.onMessageReceived(JavaScriptMessage(message: value));

void installPorchPlatform() {
  rootBundle.clear();
  WebViewPlatform.instance = _PorchPlatform();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', (data) async {
    final key = utf8.decode(
        data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    if (key.startsWith('assets/window_home/') ||
        key.startsWith('assets/scene_materials/')) {
      return ByteData.sublistView(
          Uint8List.fromList(utf8.encode('// scene fixture')));
    }
    return null;
  });
}

class _PorchPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
          PlatformWebViewControllerCreationParams params) =>
      _Controller(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
          PlatformNavigationDelegateCreationParams params) =>
      _Delegate(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
          PlatformWebViewWidgetCreationParams params) =>
      _View(params);
}

class _Delegate extends PlatformNavigationDelegate {
  _Delegate(super.params) : super.implementation();
  @override
  Future<void> setOnNavigationRequest(
      NavigationRequestCallback callback) async {}
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params) : super.implementation();
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setPlatformNavigationDelegate(
      PlatformNavigationDelegate handler) async {}
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {
    _bridge = params;
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    sendPorchMessage('ready');
  }

  @override
  Future<void> runJavaScript(String code) async {
    await Future<void>.value();
    final page = RegExp(r'"(page:|registrationPage:|pairingPage:|setupPage:)"')
        .firstMatch(code);
    if (page != null) sendPorchMessage('${page.group(1)}[0.04,0.03,0.96,0.97]');
  }
}

class _View extends PlatformWebViewWidget {
  _View(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
