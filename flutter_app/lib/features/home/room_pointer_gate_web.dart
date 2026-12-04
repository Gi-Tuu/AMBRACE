import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web 上房间 iframe 在命中测试里盖在 Flutter 卡片之上：卡片打开期间
/// 必须把 iframe 的 pointer-events 关掉，否则卡内按钮一点就被场景吞掉
/// 并触发 card:dismiss（2026-12-01 二批「读信按钮按不了」根因）。
/// 注意 webview 的 iframe 可能没有 src 属性（只有 property/srcdoc），
/// 所以按 contentDocument.URL / src property / title 三重认定。
void setRoomPointerEnabled(bool enabled) {
  final frames = web.document.querySelectorAll('iframe');
  for (var i = 0; i < frames.length; i++) {
    final node = frames.item(i);
    if (node == null || !node.isA<web.HTMLIFrameElement>()) continue;
    final frame = node as web.HTMLIFrameElement;
    var url = frame.src;
    try {
      url = frame.contentDocument?.URL ?? url;
    } catch (_) {
      // 跨域 iframe 读不到 contentDocument，忽略。
    }
    if (url.contains('window_home/room.html') ||
        frame.title == 'AMBRACE 3D') {
      frame.style.pointerEvents = enabled ? 'auto' : 'none';
    }
  }
}