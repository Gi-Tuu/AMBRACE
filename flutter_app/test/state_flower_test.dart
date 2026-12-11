// 贝壳琉璃花（2026-12-08）的静态守卫。
//
// 拍板：我的状态入口＝镜前贝壳上的一朵八瓣琉璃花，八瓣按真实八维状态长短变化；
// 点贝壳时八瓣飞到屏幕中间组成花、房间虚化；拖花瓣改数值、松手即存；
// 退出时花瓣飞回贝壳。手机里那页状态不再有「设置为默认 / 保存状态」两个按钮。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String rel) => File(rel).readAsStringSync();

void main() {
  test('场景：八瓣琉璃花建在贝壳上，按状态显示、可开可收', () {
    final room = _read('assets/window_home/room.js');
    expect(room.contains('const FLOWER_LAYER = 10'), isTrue, reason: '琉璃花要有自己的清晰图层');
    expect(room.contains('PETALS = 8'), isTrue, reason: '八片花瓣');
    expect(room.contains('if (i === 3) shellHome = shell;'), isTrue,
        reason: '花要落在最大那只贝壳上');
    expect(room.contains('function layoutFlower(now)'), isTrue);
    expect(room.contains('function openFlower()'), isTrue);
    expect(room.contains('function closeFlower()'), isTrue);
    // 花瓣长短由真实数值决定（不是死物）。
    expect(room.contains('const petalLength = (value)'), isTrue);
    expect(room.contains('window.roomFlowerSet = (values)'), isTrue,
        reason: 'Flutter 要能把真实状态推给场景');
    // 点贝壳开的是花，不再开手机里的状态页。
    expect(room.contains('if (key === "state") openFlower();'), isTrue);
    expect(room.contains('send("state:open")'), isTrue);
    // 拉到哪存到哪：松手即把八维数值交给 Flutter。
    expect(room.contains('send("state:save:"'), isTrue);
    expect(room.contains('function flowerValueAt(clientX, clientY)'), isTrue);
    // 展开时房间虚化、花瓣单独清晰。
    expect(room.contains('if (flowerClock > 0.001) {'), isTrue);
    expect(room.contains('camera.layers.set(FLOWER_LAYER);'), isTrue);
    // 退出：Esc / 系统返回 / 镜头移动都先收花。
    expect(room.contains('if (flowerOpen) {\n        closeFlower();'), isTrue);
    expect(room.contains('if (flowerOpen) closeFlower();'), isTrue);
  });

  test('场景：花瓣尖上的名字与数值标签', () {
    final room = _read('assets/window_home/room.js');
    final html = _read('assets/window_home/room.html');
    expect(room.contains('el.className = "petal-tag";'), isTrue);
    expect(room.contains('cfg.stateLabels?.[i]'), isTrue);
    expect(html.contains('.petal-tag {'), isTrue);
    expect(html.contains('body.flower-open .tag {'), isTrue,
        reason: '花开时房间标签退场');
  });

  test('Flutter：房间把八维名字推给场景，状态读写走真实接口', () {
    final home = _read('lib/features/home/window_home.dart');
    expect(home.contains("'stateLabels': ["), isTrue);
    expect(home.contains("event == 'state:open' || event.startsWith('state:save:')"), isTrue);
    expect(home.contains('Future<void> _syncUserState(String event)'), isTrue);
    expect(home.contains('await api.updateUserStates('), isTrue);
    expect(home.contains('final state = await api.getUserStates();'), isTrue);
    expect(home.contains("unawaited(_syncUserState('state:open'));"), isTrue,
        reason: '房间就绪就要把真实状态推给贝壳上的花');
  });

  test('资料页只保留镜前独立入口', () {
    expect(_read('lib/features/home/profile_screen.dart'), isNot(contains('UserVisualStateScreen')));
  });
}
